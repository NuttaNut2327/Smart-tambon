require "test_helper"
require_relative "../support/finance_fixtures"
require_relative "../support/object_store_stub"

class FiscalYearBudgetAttachmentServiceTest < ActiveSupport::TestCase
  include FinanceFixtures
  include ObjectStoreStub

  setup do
    @users = finance_org
    @budget = FiscalYearBudget.build_for(organization_key: @users[:admin].organization_key, fiscal_year: 2570, user: @users[:admin])
    @budget.save!
    stub_object_store
  end

  teardown do
    restore_object_store
    @budget&.delete
    cleanup_finance_org(@users)
  end

  def attach(period_key: "q1", upload: pdf_upload)
    FiscalYearBudgetAttachmentService.attach!(budget: @budget, period_key:, upload:, user: @users[:staff])
  end

  test "attaches a PDF to a draft period and records it" do
    revision = @budget.revision
    att = attach
    assert_equal "report.pdf", @budget.reload.period("q1").attachments.first["filename"]
    assert @stored_objects.key?(att["key"])
    assert_match %r{\Afinance/#{@budget.id}/q1/[0-9a-f-]{36}-report\.pdf\z}, att["key"]
    assert_equal %w[id filename content_type size key uploaded_by uploaded_at].sort, att.keys.sort
    entry = @budget.change_entries.last
    assert_equal ["attach", "q1", "report.pdf"], [entry.action, entry.period, entry.note]
    assert_operator @budget.revision, :>, revision
  end

  test "rejects disallowed types and oversized files" do
    assert_raises(FiscalYearBudgetAttachmentService::InvalidUpload) { attach(upload: exe_upload) }
    assert_raises(FiscalYearBudgetAttachmentService::InvalidUpload) { attach(upload: exe_upload("fake.pdf")) }
    renamed = Rack::Test::UploadedFile.new(StringIO.new("x"), "application/pdf", true, original_filename: "a.exe")
    assert_raises(FiscalYearBudgetAttachmentService::InvalidUpload) { attach(upload: renamed) }
    big = pdf_upload(content: "x" * (FiscalYearBudgetAttachmentService::MAX_FILE_SIZE + 1))
    assert_raises(FiscalYearBudgetAttachmentService::InvalidUpload) { attach(upload: big) }
    assert_empty @stored_objects
    assert_empty @budget.reload.period("q1").attachments
  end

  test "removes the stored object when saving the budget fails" do
    @budget.define_singleton_method(:save!) { |*| raise Mongoid::Errors::Validations, self }
    assert_raises(Mongoid::Errors::Validations) { attach }
    assert_empty @stored_objects
  end

  test "remove! deletes metadata and object and logs a detach" do
    att = attach
    FiscalYearBudgetAttachmentService.remove!(budget: @budget, attachment_id: att["id"], user: @users[:staff])
    assert_empty @budget.reload.period("q1").attachments
    refute @stored_objects.key?(att["key"])
    assert_equal "detach", @budget.change_entries.last.action
  end

  test "download returns the body and raises when the object is gone" do
    att = attach
    assert_equal "%PDF-1.4 test", FiscalYearBudgetAttachmentService.download(att).body.read
    @stored_objects.clear
    assert_raises(FiscalYearBudgetAttachmentService::ObjectNotFound) { FiscalYearBudgetAttachmentService.download(att) }
  end
end

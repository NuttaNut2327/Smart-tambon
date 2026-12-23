require "test_helper"
require_relative "../support/gunpai_fixtures"

class GunpaiNodeTest < ActiveSupport::TestCase
  include GunpaiFixtures

  setup { create_gunpai_world }
  teardown { destroy_gunpai_world }

  test "token is stored only as a digest and rotation invalidates the old one" do
    assert_equal Digest::SHA256.hexdigest(@token), @node.token_digest
    assert_not_includes @node.reload.attributes.to_s, @token
    assert_equal @node, GunpaiNode.authenticate(@token)
    fresh = @node.issue_token!
    assert_nil GunpaiNode.authenticate(@token)
    assert_equal @node, GunpaiNode.authenticate(fresh)
    @node.revoke!
    assert @node.reload.revoked?
    assert_nil GunpaiNode.authenticate(fresh)
    assert_nil GunpaiNode.authenticate("")
    assert_nil GunpaiNode.authenticate(nil)
  end

  test "token digests are unique while several nodes may still have none" do
    2.times { |index| GunpaiNode.create!(name: "ยังไม่มี token #{index}", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id) }
    duplicate = GunpaiNode.new(name: "ซ้ำ", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id, token_digest: @node.token_digest)
    assert_raises(Mongo::Error::OperationFailure) { duplicate.save! }
  end

  test "responsible user decides the organization and cannot be a system admin" do
    assert_equal @staff.organization_key, @node.organization_key
    @node.organization_key = @outsider.organization_key
    assert @node.valid?
    assert_equal @staff.organization_key, @node.organization_key
    @node.responsible_user_id = @system_admin.id
    assert_not @node.valid?
  end

  test "responsible user must cover the node subdistrict" do
    @node.subdistrict_id = @other_subdistrict.id
    assert_not @node.valid?
    assert GunpaiNode.new(name: "อีกองค์กร", subdistrict_id: @other_subdistrict.id, responsible_user_id: @outsider.id).valid?
  end

  test "organization stays fixed when the responsible user moves away" do
    organization_key = @node.organization_key
    @staff.update!(organization_key: @outsider.organization_key)
    @node.name = "ชื่อใหม่"
    assert_not @node.save
    assert @node.errors.include?(:responsible_user_id)
    assert_nil @node.responsible_user
    @node.reload
    assert_equal organization_key, @node.organization_key
    assert_nil @node.responsible_user

    @node.responsible_user_id = @admin.id
    assert @node.save
    assert_equal [organization_key, @admin], [@node.reload.organization_key, @node.responsible_user]
  end

  test "organization cannot be moved together with the responsible user" do
    organization_key = @node.organization_key
    assert_not @node.update(organization_key: @outsider.organization_key, responsible_user_id: @outsider.id)
    assert_equal [organization_key, @staff.id], [@node.reload.organization_key, @node.responsible_user_id]
  end

  test "acting user limits both the area and the organization" do
    @node.acting_user = @admin
    assert @node.valid?
    @node.acting_user = @outsider
    assert_not @node.valid?, "an overlapping area must not be enough"
    @node.acting_user = @system_admin
    assert @node.valid?
  end

  test "responsible user is nil once the account is no longer valid for the node" do
    assert_equal @staff, @node.responsible_user
    @staff.update!(organization_key: @outsider.organization_key)
    assert_nil @node.responsible_user
    @staff.update!(organization_key: @node.organization_key, role: :system_admin)
    assert_nil @node.responsible_user
    @staff.update!(role: :subdistrict_user, subdistrict: @other_subdistrict)
    assert_nil @node.responsible_user
    @staff.update!(subdistrict: @subdistrict)
    assert_equal @staff, @node.responsible_user
    @staff.destroy!
    assert_nil @node.responsible_user
  end

  test "token rotation and revocation work without a valid responsible user and keep the organization" do
    organization_key = @node.organization_key
    @staff.update!(organization_key: @outsider.organization_key)
    assert_equal @node, GunpaiNode.authenticate(@node.issue_token!)
    @node.revoke!
    @node.reload
    assert @node.revoked?
    assert_equal organization_key, @node.organization_key
  end

  test "duty window crosses midnight in Bangkok time" do
    assert @node.duty_time?(Time.iso8601("2026-12-23T18:00:00+07:00"))
    assert @node.duty_time?(Time.iso8601("2026-12-23T22:59:00Z")) # 05:59 Bangkok
    assert_not @node.duty_time?(Time.iso8601("2026-12-24T06:00:00+07:00"))
    assert_not @node.duty_time?(Time.iso8601("2026-12-23T12:00:00+07:00"))
  end

  test "duty window can stay inside one day or cover all day" do
    @node.assign_attributes(duty_from: "08:30", duty_to: "16:30")
    assert @node.duty_time?(Time.iso8601("2026-12-23T08:30:00+07:00"))
    assert_not @node.duty_time?(Time.iso8601("2026-12-23T16:30:00+07:00"))
    assert_not @node.duty_time?(Time.iso8601("2026-12-23T08:29:59+07:00"))
    @node.assign_attributes(duty_from: "08:00", duty_to: "08:00")
    assert @node.duty_time?(Time.iso8601("2026-12-23T03:00:00+07:00"))
  end

  test "duty times must be 24-hour clock values" do
    ["24:00", "8:00", "18:60", "18:00\n", ""].each do |value|
      @node.duty_from = value
      assert_not @node.valid?, "#{value.inspect} must be rejected"
    end
    @node.duty_from = "23:59"
    assert @node.valid?
  end

  test "online for five minutes after the last heartbeat" do
    assert_not @node.online?
    @node.last_seen_at = 5.minutes.ago + 1.second
    assert @node.online?
    @node.last_seen_at = 6.minutes.ago
    assert_not @node.online?
  end

  test "visibility and management follow the organization, not the area" do
    assert_equal [@node], GunpaiNode.visible_to(@admin).to_a
    assert_equal [@node], GunpaiNode.visible_to(@staff).to_a
    assert_equal [@node], GunpaiNode.visible_to(@system_admin).to_a
    assert_empty GunpaiNode.visible_to(@outsider).to_a
    assert_empty GunpaiNode.visible_to(User.new(role: :subdistrict_admin)).to_a

    assert @node.manageable_by?(@admin)
    assert @node.manageable_by?(@system_admin)
    assert_not @node.manageable_by?(@staff)
    assert_not @node.manageable_by?(@outsider)
  end
end

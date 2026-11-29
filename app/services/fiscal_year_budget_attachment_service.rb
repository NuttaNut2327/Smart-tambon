require "aws-sdk-s3"
require "securerandom"

# Optional e-LAAS report files attached to a FiscalYearBudget period as evidence. Metadata lives on the
# period (attachments array); the file itself in the same MinIO bucket as the other upload services.
#
# Metadata is persisted only through the parent budget.save! so that `revision` (the optimistic-lock
# token) is bumped. The caller decides who may attach or remove (FiscalYearBudgetWorkflow#can_edit?).
class FiscalYearBudgetAttachmentService
  class InvalidUpload < StandardError; end
  class ObjectNotFound < StandardError; end

  ALLOWED_TYPES = {
    "application/pdf" => %w[pdf],
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" => %w[xlsx],
    "application/vnd.ms-excel" => %w[xls csv],
    "text/csv" => %w[csv],
    "application/csv" => %w[csv],
    "image/png" => %w[png],
    "image/jpeg" => %w[jpg jpeg]
  }.freeze
  MAX_FILE_SIZE = 20.megabytes
  TYPE_MESSAGE = "รองรับเฉพาะไฟล์ PDF, Excel (xlsx, xls), CSV, PNG และ JPEG".freeze

  def self.attach!(budget:, period_key:, upload:, user:)
    raise InvalidUpload, "กรุณาเลือกไฟล์ที่จะแนบ" if upload.blank? || !upload.respond_to?(:original_filename)

    period = budget.period(period_key) or raise InvalidUpload, "ช่วงเวลาไม่ถูกต้อง"
    filename = safe_filename(upload.original_filename)
    content_type = upload.content_type.to_s.downcase.split(";").first.to_s.strip
    validate!(upload, filename, content_type)

    id = SecureRandom.uuid
    key = "finance/#{budget.id}/#{period.key}/#{id}-#{filename}"
    upload.tempfile.rewind
    put_object(key, upload.tempfile.read, content_type)
    attachment = { "id" => id, "filename" => filename, "content_type" => content_type, "size" => upload.size, "key" => key,
                   "uploaded_by" => user.username, "uploaded_at" => Time.current }
    begin
      period.attachments = Array(period.attachments) + [attachment]
      log(budget, user, "attach", period.key, filename)
      budget.updated_by_id = user.id
      budget.save!
    rescue StandardError
      delete_object(key)
      budget.reload if budget.persisted?
      raise
    end
    attachment
  end

  # Metadata first, object second: a failed save never orphans a file reference, and a failed delete
  # only leaves an unreferenced object. Returns the removed attachment, or nil when it was not found.
  def self.remove!(budget:, attachment_id:, user:)
    period = budget.periods.detect { |candidate| Array(candidate.attachments).any? { |item| item["id"] == attachment_id.to_s } }
    return unless period

    attachment = period.attachments.find { |item| item["id"] == attachment_id.to_s }
    period.attachments = period.attachments.reject { |item| item["id"] == attachment_id.to_s }
    log(budget, user, "detach", period.key, attachment["filename"])
    budget.updated_by_id = user.id
    budget.save!
    delete_object(attachment["key"])
    attachment
  rescue Mongoid::Errors::Validations
    budget.reload if budget.persisted?
    raise
  end

  def self.download(attachment)
    client.get_object(bucket: bucket, key: attachment.fetch("key"))
  rescue Aws::S3::Errors::NoSuchKey, Aws::S3::Errors::NotFound
    raise ObjectNotFound
  end

  def self.validate!(upload, filename, content_type)
    extension = File.extname(filename).delete_prefix(".").downcase
    raise InvalidUpload, TYPE_MESSAGE unless ALLOWED_TYPES.fetch(content_type, []).include?(extension)
    raise InvalidUpload, "ไฟล์ต้องมีขนาดไม่เกิน #{MAX_FILE_SIZE / 1.megabyte} MB" if upload.size > MAX_FILE_SIZE
    raise InvalidUpload, "ไฟล์ว่างเปล่า" if upload.size.zero?
  end

  def self.safe_filename(name)
    base = File.basename(name.to_s.tr("\\", "/")).gsub(/[[:cntrl:]]/, "").strip
    base.presence || "file"
  end

  def self.log(budget, user, action, period_key, filename)
    budget.change_entries.build(user_id: user.id, username: user.username, action: action, period: period_key, note: filename)
  end

  def self.put_object(key, body, content_type)
    client.put_object(bucket: bucket, key: key, body: body, content_type: content_type)
  end

  def self.delete_object(key)
    client.delete_object(bucket: bucket, key: key)
  rescue Aws::S3::Errors::NoSuchKey, Aws::S3::Errors::NotFound
    nil
  end

  def self.client
    @client ||= Aws::S3::Client.new(
      endpoint: ENV.fetch("MINIO_ENDPOINT", "http://minio:9000"),
      access_key_id: ENV.fetch("MINIO_ACCESS_KEY", "minioadmin"),
      secret_access_key: ENV.fetch("MINIO_SECRET_KEY", "minioadmin123"),
      region: ENV.fetch("MINIO_REGION", "us-east-1"),
      force_path_style: true
    )
  end

  def self.bucket
    ENV.fetch("MINIO_BUCKET", "smart-tambon-incidents")
  end

  private_class_method :validate!, :safe_filename, :log, :put_object, :delete_object, :client, :bucket
end

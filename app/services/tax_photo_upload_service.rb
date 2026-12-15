class TaxPhotoUploadService
  InvalidUpload = IncidentPhotoUploadService::InvalidUpload
  ObjectNotFound = IncidentPhotoUploadService::ObjectNotFound

  MAX_FILES = 8
  MAX_FILE_SIZE = 10.megabytes
  ALLOWED_TYPES = %w[image/jpeg image/png image/webp].freeze
  ACCEPT = ALLOWED_TYPES.join(",").freeze

  def self.uploads_from(params)
    Array(params.dig(:tax_record, :photos)).compact_blank
  end

  def self.sign_uploads_from(params)
    raw = params.dig(:tax_record, :sign_photos)
    uploads = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
    uploads.filter_map do |sign_id, upload|
      [sign_id.to_s, upload] if upload.present?
    end
  end

  def self.validate!(uploads, existing_count: 0)
    raise InvalidUpload, "แนบรูปได้ไม่เกิน #{MAX_FILES} รูปต่อรายการ" if uploads.size + existing_count > MAX_FILES

    uploads.each do |upload|
      raise InvalidUpload, "รองรับเฉพาะภาพ JPG, PNG และ WebP" unless ALLOWED_TYPES.include?(ImageLibrary.content_type_for(upload))
      raise InvalidUpload, "รูปแต่ละรูปต้องมีขนาดไม่เกิน 10 MB" if upload.size > MAX_FILE_SIZE
    end
  end

  def self.attach!(record, uploads)
    added = []
    uploads.each do |upload|
      added << IncidentPhotoUploadService.store!(prefix: "tax_records/#{record.id}", upload: upload)
    end
    record.set(photos: Array(record.photos) + added)
  rescue StandardError
    added.each { |photo| IncidentPhotoUploadService.delete_photo(photo) }
    raise
  end

  def self.attach_signs!(record, uploads)
    added = []
    uploads.each do |sign_id, upload|
      added << IncidentPhotoUploadService.store!(prefix: "tax_records/#{record.id}", upload: upload).merge("sign_id" => sign_id)
    end
    record.set(photos: Array(record.photos) + added)
  rescue StandardError
    Array(added).each { |photo| IncidentPhotoUploadService.delete_photo(photo) }
    raise
  end

  def self.remove!(record, photo_ids)
    removed, kept = Array(record.photos).partition { |photo| Array(photo_ids).map(&:to_s).include?(photo["id"]) }
    record.set(photos: kept)
    removed.each { |photo| IncidentPhotoUploadService.delete_photo(photo) }
  end

  def self.purge!(record)
    Array(record.photos).each { |photo| IncidentPhotoUploadService.delete_photo(photo) }
  end

  def self.download(photo, variant: nil)
    IncidentPhotoUploadService.download(photo, variant: variant)
  end
end

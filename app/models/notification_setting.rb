require "ipaddr"

# Central messaging configuration edited by the system admin. Each อบต. adds its own
# group IDs or public-address topics as NotificationChannel records.
class NotificationSetting
  include Mongoid::Document
  include Mongoid::Timestamps
  include EncryptedSecrets

  ENV_FALLBACKS = {
    "line_channel_access_token" => "LINE_CHANNEL_ACCESS_TOKEN", "line_channel_secret" => "LINE_CHANNEL_SECRET",
    "telegram_bot_token" => "TELEGRAM_BOT_TOKEN"
  }.freeze

  field :singleton_key, type: String, default: "notifications"
  field :line_enabled, type: Boolean, default: true
  field :line_bot_name, type: String
  field :line_reply_group_id, type: Boolean, default: true
  field :pa_mqtt_host, type: String
  field :pa_mqtt_port, type: String
  field :pa_mqtt_tls, type: Boolean, default: true
  field :pa_mqtt_verify_server, type: Boolean, default: true
  field :pa_mqtt_username, type: String
  field :telegram_enabled, type: Boolean, default: true
  field :signal_enabled, type: Boolean, default: false
  field :signal_api_url, type: String
  field :signal_number, type: String
  field :webhook_enabled, type: Boolean, default: true
  field :public_base_url, type: String
  field :updated_by, type: String

  encrypted_secret :line_channel_access_token, purpose: "notification-secrets"
  encrypted_secret :line_channel_secret, purpose: "notification-secrets"
  encrypted_secret :pa_mqtt_password, purpose: "notification-secrets", strip: false
  encrypted_secret :telegram_bot_token, purpose: "notification-secrets"

  index({ singleton_key: 1 }, unique: true)

  validate :urls_must_be_http
  validate :validate_pa_mqtt_settings
  before_validation :normalize

  def self.current
    find_or_create_by!(singleton_key: "notifications")
  rescue Mongo::Error, Mongoid::Errors::MongoidError
    new
  end

  # Saved value first, then the environment, so .env keeps working.
  def secret(name) = public_send(name).presence || ENV[ENV_FALLBACKS.fetch(name.to_s)].presence
  def secret_source(name) = public_send(name).present? ? "settings" : (ENV[ENV_FALLBACKS.fetch(name.to_s)].present? ? "env" : nil)

  def line_ready? = line_enabled? && secret("line_channel_access_token").present?
  def signal_ready? = signal_enabled? && signal_api_url.present? && signal_number.present?
  def kind_available?(kind)
    { "line" => line_enabled?, "telegram" => telegram_enabled?, "signal" => signal_enabled?, "webhook" => webhook_enabled?,
      "facebook" => true, "instagram" => true, "pa_mqtt" => pa_mqtt_host.present? || ENV["MQTT_URL"].present? }.fetch(kind.to_s, false)
  end

  def pa_mqtt_connection
    return ENV["MQTT_URL"].presence if pa_mqtt_host.blank?

    host, url_port = pa_mqtt_address
    { host:, port: pa_mqtt_port&.to_i || url_port, ssl: pa_mqtt_uses_tls?, verify_host: pa_mqtt_verify_server != false,
      username: pa_mqtt_username, password: pa_mqtt_password }
  end

  def pa_mqtt_uses_tls? = pa_mqtt_url? || pa_mqtt_tls?

  def base_url = public_base_url.presence || ENV["APP_URL"].presence

  private

  def normalize
    %i[line_bot_name signal_api_url signal_number public_base_url pa_mqtt_host pa_mqtt_port pa_mqtt_username].each do |key|
      self[key] = self[key].to_s.strip.presence
    end
    self.signal_api_url = signal_api_url&.delete_suffix("/")
    self.public_base_url = public_base_url&.delete_suffix("/")
  end

  def validate_pa_mqtt_settings
    if pa_mqtt_port.present? && (!pa_mqtt_port.match?(/\A[0-9]+\z/) || !(1..65_535).cover?(pa_mqtt_port.to_i))
      errors.add(:base, "Port ของ MQTT ต้องเป็นเลขจำนวนเต็มระหว่าง 1 ถึง 65535")
    end
    return if pa_mqtt_host.blank?

    host, url_port = pa_mqtt_address
    unless host && valid_mqtt_host?(host)
      errors.add(:base, "Host ของ MQTT ต้องเป็นชื่อโฮสต์, IP หรือที่อยู่ mqtts:// โดยกรอก Username และ Password แยกจาก Host")
    end
    if url_port && !(1..65_535).cover?(url_port)
      errors.add(:base, "Port ในที่อยู่ mqtts:// ต้องอยู่ระหว่าง 1 ถึง 65535")
    elsif url_port && pa_mqtt_port.present? && pa_mqtt_port.to_i != url_port
      errors.add(:base, "Port ในที่อยู่ mqtts:// ต้องตรงกับช่อง Port หรือเว้นช่อง Port ไว้")
    end
    errors.add(:base, "กรุณากรอก Username ของ MQTT เมื่อใช้ Password") if pa_mqtt_password? && pa_mqtt_username.blank?
  end

  def pa_mqtt_url? = pa_mqtt_host.to_s.match?(%r{\Amqtts://}i)

  def pa_mqtt_address
    return [pa_mqtt_host, nil] unless pa_mqtt_url?

    uri = URI.parse(pa_mqtt_host)
    return if uri.userinfo || uri.path.present? || uri.query || uri.fragment

    [uri.hostname, uri.port]
  rescue URI::Error
    nil
  end

  def valid_mqtt_host?(host)
    if host.include?(":")
      return host.match?(/\A[\da-f:.]+\z/i) && IPAddr.new(host).ipv6?
    end

    host.length <= 253 && host.match?(/\A[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*\.?\z/i)
  rescue IPAddr::InvalidAddressError
    false
  end

  def urls_must_be_http
    { signal_api_url: signal_api_url, public_base_url: public_base_url }.each do |key, value|
      next if value.blank?

      uri = URI.parse(value)
      errors.add(key, "ต้องขึ้นต้นด้วย http:// หรือ https://") unless %w[http https].include?(uri.scheme) && uri.host.present?
    rescue URI::InvalidURIError
      errors.add(key, "ไม่ใช่ URL ที่ถูกต้อง")
    end
  end
end

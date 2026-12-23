# Prevent credentials and authentication tokens from being written to Rails logs.
Rails.application.config.filter_parameters += [
  :password,
  :password_confirmation,
  :current_password,
  :pa_mqtt_host, # A pasted broker URL may contain credentials.
  :token,
  :authenticity_token,
  :reset_password_token,
  :image_base64
]

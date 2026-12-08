# Be sure to restart your server when you modify this file.

# Configure sensitive parameters which will be filtered from the log file.
Rails.application.config.filter_parameters += [
  :password, :email, :passw, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :redirect_uri,
  # The thumbprint of an app's device key (`dpop_jkt` at sign-in): an
  # identifier of the device. `subject_token` and `id_token` are covered
  # by :token above.
  :jkt
]

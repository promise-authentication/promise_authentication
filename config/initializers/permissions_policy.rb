# Browser features no page here uses. Set as a plain header: Rails' own
# permissions_policy DSL still sends the retired Feature-Policy header,
# which current browsers ignore.
Rails.application.config.action_dispatch.default_headers['Permissions-Policy'] =
  %w[camera microphone geolocation usb payment gyroscope magnetometer accelerometer]
  .map { |feature| "#{feature}=()" }.join(', ')

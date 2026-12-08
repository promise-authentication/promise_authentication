require_relative 'boot'

require 'rails/all'


# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module PromiseAuthentication
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 6.0
    # Every redirect_to to another host must say allow_other_host: true, so a
    # redirect built from a request parameter can't silently leave the site.
    config.action_controller.raise_on_open_redirects = true

    # Settings in config/environments/* take precedence over those specified here.
    # Application configuration can go into files in config/initializers
    # -- all .rb files in that directory are automatically loaded after loading
    # the framework and any gems in your application.

    # The public host that links in mails and the id_token issuer point at.
    # Staging (beta.promiseauthentication.org) sets PROMISE_HOST, so its mails
    # and tokens never send anyone to production.
    config.x.promise_host = ENV.fetch('PROMISE_HOST', 'promiseauthentication.org')

    config.action_mailer.default_url_options = {
      host: config.x.promise_host,
      protocol: 'https'
    }
  end
end

require Rails.root.join("lib", "markdown_template_handler")

# The example account /about/data shows the stored data of. It is created
# once by `rake about:demo_user`; the page itself only reads.
module AboutDemo
  EMAIL = 'test@example.com'.freeze

  class NotSetUp < StandardError; end

  module_function

  # Never a default: a missing variable must fail loudly, not leave the
  # account guessable.
  def password = ENV.fetch('PROMISE_PASSWORD_FOR_TEST_USER')

  def create!
    return false if Authentication::Services::Authenticate::Existing.known?(EMAIL)

    Authentication::Services::Authenticate.new(email: EMAIL, password: password).register!
    true
  end

  # Deriving the vault key costs two Argon2 runs, so a crawler hitting the
  # page must not trigger them on every request.
  def user_id_and_vault_key
    Rails.cache.fetch('about_demo/vault_key', expires_in: 1.day) do
      Authentication::Services::Authenticate::Existing.call(EMAIL, password) or raise NotSetUp
    end
  rescue Authentication::Password::NotMatching
    raise NotSetUp
  end
end

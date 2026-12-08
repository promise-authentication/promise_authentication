module AuthenticatedConcern
  extend ActiveSupport::Concern

  included do
    helper_method :logged_in?
    helper_method :current_user
    helper_method :login_configuration
    helper_method :registration_configuration

    before_action :flag_remember_me_cookies
  end

  # The "remember me" cookies carry the user id and the vault key, so a
  # script must never read them (httponly) and other sites must not get
  # them sent along on their POSTs (SameSite=Lax; top-level GET links from
  # relying parties and the magic link in the mail still carry them).
  REMEMBER_ME_COOKIES = %i[user_id vault_key_base64 email].freeze

  def require_signed_id
    redirect_to login_path(redirect_to: url_for) unless logged_in?
  end

  def logged_in?
    current_user_email.present? &&
      current_user_id.present? &&
      current_user_vault_key.present? &&
      current_user_personal_data.present?
  end

  def current_user
    @current_user ||= OpenStruct.new({
                                       email: current_user_email,
                                       id: current_user_id,
                                       data: current_user_personal_data,
                                       vault_key: current_user_vault_key,
                                       unique: OpenStruct.new({
                                                                color: unique_color,
                                                                character: unique_character
                                                              })
                                     })
  end

  def current_user_personal_data
    return nil unless current_user_vault_key.present?

    @personal_data ||= lambda do
      Authentication::Vault.personal_data(current_user_id, current_user_vault_key)
    end.call
  end

  def current_user_email
    cookies.encrypted[:email] || session[:email]
  end

  def current_user_id
    cookies.encrypted[:user_id] || session[:user_id]
  end

  def current_user_vault_key
    base64 = cookies.encrypted[:vault_key_base64] || session[:vault_key_base64]
    Base64.strict_decode64(base64) if base64
  end

  def something_unique
    return nil unless logged_in?

    @something_unique ||= ::Authentication::SomethingUnique.find(current_user_id)
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def unique_color
    something_unique&.color
  end

  def unique_character
    something_unique&.character
  end

  def do_sign_in(auth_request)
    if params[:remember_me].present?
      remember!(:user_id, auth_request.user_id)
      remember!(:vault_key_base64, auth_request.vault_key_base64)
      remember!(:email, params[:email])
    end
    session[:user_id] = auth_request.user_id
    session[:vault_key_base64] = auth_request.vault_key_base64
    session[:email] = params[:email]
  end

  def update_email_in_session_and_cookies(new_email)
    remember!(:email, new_email) if cookies.encrypted[:email].present?
    return unless session[:email].present?

    session[:email] = new_email
  end

  def remember!(name, value)
    cookies.encrypted.permanent[name] = {
      value: value, httponly: true, same_site: :lax, secure: Rails.env.production?
    }
    session[:remember_me_flagged] = true
  end

  # Cookies set before remember! existed lack the flags, and a request
  # doesn't tell which flags a cookie has. So re-issue them once per
  # session; every cookie written since then went through remember!.
  def flag_remember_me_cookies
    return if session[:remember_me_flagged]

    REMEMBER_ME_COOKIES.each do |name|
      value = cookies.encrypted[name]
      remember!(name, value) if value.present?
    end
  end

  def do_logout!
    reset_session
    cookies.delete :user_id
    cookies.delete :vault_key_base64
    cookies.delete :email
  end

  # dpop_jkt: the thumbprint of the app's device key (RFC 9449 §10). Carried
  # through the sign-in like the other parameters and stored with the
  # id_token's exchange grant; see Oauth2::IdTokenGrant.
  def login_configuration
    params.permit(:client_id, :redirect_uri, :nonce, :redirect_to, :prompt, :dpop_jkt)
  end

  def registration_configuration(*args)
    list = %i[email email_verification_code remember_me].reject { |item| args.include?(item) }
    login_configuration.merge params.permit(list)
  end
end

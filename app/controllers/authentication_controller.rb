class AuthenticationController < ApplicationController
  skip_before_action :verify_authenticity_token, only: [:authenticate]
  before_action :require_signed_id, except: %i[verify_password authenticate logout]

  # Every password check costs an Argon2 hash. Per IP against floods and
  # one-machine guessing; per account against guessing spread over many
  # IPs. The account limit is a short window on purpose: whoever floods
  # someone's address locks them out for minutes, not for the day.
  limit_requests 'ip', to: 30, within: 5.minutes, only: :authenticate
  limit_requests 'account', to: 10, within: 15.minutes, only: :authenticate,
                            by: -> { rate_limit_email_key(params[:email]) }

  rescue_from Authentication::RelyingParty::WellKnownUnavailable, with: :relying_party_unreachable

  def confirm
    return unless relying_party.blank?

    redirect_to url_from(params[:redirect_to]) || dashboard_path
  end

  def relogin
    do_logout!
    flash[:slide_class] = 'a-slide-in-from-left'
    redirect_to login_path(login_configuration)
  end

  # A relying party may send the user back after logout, but never with a
  # silent redirect: anyone can name any destination (and any domain can be
  # a relying party), so a redirect would make Promise's trusted address a
  # stepping stone to a phishing page. The user sees where they are going
  # and continues with a click.
  def logout
    do_logout!
    @destination = logout_destination
    return redirect_to login_path(login_configuration) unless @destination

    render :logged_out
  end

  def go_to
    if relying_party.present?
      id_token = Authentication::Services::GetIdToken.new(
        user_id: current_user.id,
        relying_party_id: relying_party.id,
        vault_key: current_user.vault_key,
        nonce: login_configuration[:nonce]
      ).id_token

      # via: 'password' when handed off straight from the password form,
      # 'confirm' when the confirm page's button was pressed (already
      # signed in, just registered, or retrying a handoff). Repeated
      # 'confirm' + 'app' handoffs point at an app that didn't open.
      track_sign_in_step 'handed_off',
                         via: action_name == 'authenticate' ? 'password' : 'confirm',
                         handoff: custom_scheme_handoff? ? 'app' : 'web'
      Statistics::SignInEvent.create(
        token_id: id_token.jti,
        user_id: id_token.sub,
        relying_party_id: id_token.aud
      )
      # Lets this id_token be exchanged at /oauth2/token, once per audience,
      # by the device key the sign-in was started with (and by no other).
      Oauth2::IdTokenGrant.record!(id_token, dpop_jkt: login_configuration[:dpop_jkt])

      redirect_to relying_party.redirect_uri(
        id_token: id_token,
        login_configuration: login_configuration
      ), allow_other_host: true

      # An app handoff via custom scheme may go nowhere (no app on this
      # device — desktop browsers refuse the redirect outright), and the
      # user's next press of the button must re-issue rather than bounce
      # to login off a dead session. Web handoffs keep the forget-me-
      # after-handoff behavior.
      reset_session unless custom_scheme_handoff?
    else
      redirect_to dashboard_path
    end
  end

  def authenticate
    do_logout!

    @auth_request = ::Authentication::Services::Authenticate.new params.permit(:email, :password)
    @auth_request.relying_party_id = relying_party&.id

    if @auth_request.valid?
      if @auth_request.existing!
        do_sign_in(@auth_request)
        track_sign_in_step 'signed_in'

        go_to
      else
        redirect_to login_path(registration_configuration)
      end
    else
      flash[:remember_me] = params[:remember_me]
      if @auth_request.errors.include?(:email)
        flash[:email_message] = @auth_request.errors.full_messages_for(:email).first
      else
        track_sign_in_step 'password_failed'
        flash[:password_message] = @auth_request.errors.full_messages_for(:password).first
      end
      redirect_to verify_password_path(registration_configuration)
    end
  rescue Authentication::Password::NotMatching
    track_sign_in_step 'password_failed'
    flash[:password_message] = t('.password_not_correct')
    redirect_to verify_password_path(registration_configuration)
  end

  private

  # The party's site couldn't be reached to verify the redirect_uri — even
  # after HTTP retries and the last-good-config fallback. The user is
  # already signed in when this raises, so land them on the confirm page:
  # its go-to button is the retry.
  def relying_party_unreachable(exception)
    Airbrake.notify(exception) if defined?(Airbrake)
    flash[:error] = t('authentication.confirm.relying_party_unreachable',
                      relying_party_name: relying_party.name)
    redirect_to confirm_path(login_configuration)
  end

  # The redirect_uri to offer after logout, with the label to show for it:
  # the host of a web address, or the app's scheme. Never script or
  # local-content schemes.
  def logout_destination
    uri = URI.parse(params[:redirect_uri].to_s)
    scheme = uri.scheme.to_s.downcase

    if %w[http https].include?(scheme)
      { url: uri.to_s, label: uri.host } if uri.host.present?
    elsif scheme.match?(/\A[a-z][a-z0-9+.-]*\z/) && !%w[javascript data vbscript file blob about].include?(scheme)
      { url: uri.to_s, label: "#{scheme}://" }
    end
  rescue URI::InvalidURIError
    nil
  end
end

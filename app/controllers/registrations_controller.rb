class RegistrationsController < ApplicationController
  layout 'authentication'

  helper_method :mockup_mail

  # create tells known from unknown addresses, so it also slows address
  # enumeration. verify_human sends the verification mail (behind
  # Turnstile): per address, so nobody can bury an inbox in mails.
  limit_requests 'start', to: 30, within: 5.minutes, only: :create
  limit_requests 'mail_ip', to: 10, within: 15.minutes, only: :verify_human, if: :post_request?
  limit_requests 'mail_email', to: 5, within: 1.hour, only: :verify_human, if: :post_request?,
                               by: -> { rate_limit_email_key(params[:email]) }

  # Both steps check the four-character code (30^4 = 810,000 values),
  # and a wrong code no longer gets replaced after MAX_RESENDS, so
  # without a limit the code could be brute forced. One bucket per
  # address across both actions, plus a daily cap: at most 50 guesses
  # a day for any one address, wherever they come from.
  limit_requests 'code_ip', to: 30, within: 15.minutes, only: %i[verify_email create_password], if: :post_request?
  limit_requests 'code_email', to: 15, within: 15.minutes, only: %i[verify_email create_password],
                               if: :post_request?, by: -> { rate_limit_email_key(params[:email]) }
  limit_requests 'code_email_daily', to: 50, within: 1.day, only: %i[verify_email create_password],
                                     if: :post_request?, by: -> { rate_limit_email_key(params[:email]) }

  # The verify_email page polls status every 5 s; magic links carry a
  # random token, so this only guards against floods.
  limit_requests 'status', to: 60, within: 1.minute, only: :status, page: false
  limit_requests 'magic', to: 30, within: 5.minutes, only: :magic

  def new
    do_logout! if logged_in? && (login_configuration[:prompt] == 'login')

    old_flash = flash.to_h
    reset_session
    old_flash.each do |k, v|
      flash.now[k] = v
    end

    return unless logged_in?

    redirect_to confirm_path(login_configuration)
  end

  def create
    flash[:slide_class] = 'a-slide-in-from-right'
    email = registration_configuration[:email]
    @email_validator = EmailInquire.validate(email)
    if (dots_fixed = EmailSyntax.dots_fixed(email))
      @email_validator = EmailInquire::Response.new(email: email)
      @email_validator.status = :hint
      @email_validator.replacement = dots_fixed
    end

    # A warning can be overruled by sending the same address again; an
    # address SMTP will refuse can't.
    bypass_email_check = email == params[:email_validation_shown_for] && !dots_fixed

    if @email_validator.valid? || bypass_email_check
      if ::Authentication::Services::Authenticate::Existing.known?(email)
        track_sign_in_step 'started'
        redirect_to verify_password_path(registration_configuration)
      else
        track_registration_step 'started'
        code = EmailVerificationCode.active_for_cleartext(email)
        if code
          redirect_to verify_email_registrations_path(registration_configuration)
        else
          redirect_to verify_human_registrations_path(registration_configuration)
        end
      end
    else
      render action: :new
    end
  end

  def verify_human
    return redirect_to confirm_path(login_configuration) if logged_in?
    return unless request.post?

    pass_turnstile!
    track_registration_step 'human_verified'

    # Prepare the email for verification
    email_verifier.generate_and_send_verification_code!
    track_registration_step 'mail_sent'

    # Redirect to email verification
    flash[:slide_class] = 'a-slide-in-from-right'
    redirect_to verify_email_registrations_path(registration_configuration)
  rescue TurnstileConcern::NotPassedError
    Rails.logger.warn 'Turnstile token rejected on verify_human'
    @turnstile_rejected = true
    render action: :verify_human
  rescue Net::SMTPFatalError, Net::SMTPSyntaxError, Net::SMTPServerBusy, Net::OpenTimeout, Net::ReadTimeout => e
    report_mail_failure(e)
    # No mail left, so no code may wait for one: otherwise the next attempt
    # skips straight to "check your mail" for a mail that never comes.
    email_verifier.reset!
    @smtp_error = e
    render action: :new
  end

  def verify_email
    @code = email_verifier.verifier

    return redirect_to stale_flow_destination if @code.nil?

    track_bounce_shown if @code.bounced? && request.get?
    return unless request.post?

    if verify_email_verification_code!
      # If the code is valid, redirect to the passwords page
      track_registration_step 'confirmed_code'
      flash[:slide_class] = 'a-slide-in-from-right'
      redirect_to create_password_registrations_path(registration_configuration)
    elsif email_verifier.can_resend?
      # If the code is invalid, we send the mail, with a new code
      email_verifier.generate_and_send_verification_code!(old_code: @code.code)
      track_registration_step 'mail_sent', resend: true
      @code = email_verifier.verifier
      flash.now[:resent_code] = true
      render action: :verify_email
    else
      flash.now[:error] = I18n.t('too_many_codes_sent')
      render action: :verify_email
    end
  end

  # Polled by the verify_email page so a tab parked there follows the
  # flow when it completes elsewhere (e.g. the mail link opened in
  # another browser). Reveals nothing the create action doesn't already:
  # posting an email there also branches on whether the account exists.
  # Also the moment to find out whether the mail bounced: the page then
  # reloads itself and renders the bounce notice instead of the wait.
  def status
    code = email_verifier.verifier
    return render json: { redirect_to: stale_flow_destination(celebrate: '0') } if code.nil?

    if Bounces.detect!(code, email: registration_configuration[:email]).bounced?
      render json: { redirect_to: verify_email_registrations_path(registration_configuration(:email_verification_code)) }
    else
      head :no_content
    end
  end

  def magic
    payload = MagicLink.redeem(params[:token])

    if payload.nil?
      flash[:error] = I18n.t('magic_link_invalid')
      return redirect_to login_path
    end

    configuration = payload.slice('email', 'client_id', 'redirect_uri', 'nonce', 'redirect_to', 'prompt')

    code = EmailVerificationCode.active_for_cleartext(payload['email'])

    if code.nil?
      # The code has expired or registration already finished. The payload
      # decrypted, so we can at least restore the flow with the e-mail
      # prefilled and the relying-party context intact.
      flash[:error] = I18n.t('magic_link_invalid')
      return redirect_to login_path(configuration)
    end

    if code.code.upcase != payload['code'].to_s.upcase
      # A newer code has been issued since this mail was sent.
      flash[:error] = I18n.t('magic_link_superseded')
      return redirect_to verify_email_registrations_path(configuration)
    end

    track_registration_step 'confirmed_magic_link'
    flash[:slide_class] = 'a-slide-in-from-right'
    redirect_to create_password_registrations_path(configuration.merge('email_verification_code' => code.code))
  end

  def create_password
    return redirect_to confirm_path(login_configuration) if logged_in?
    return unless request.post?
    return flash[:password_error] = 'blank' unless params[:password].strip.present?
    return flash[:password_error] = 'not_matching' unless params[:password] == params[:password_confirmation]
    return handle_stale_verification_code unless verify_email_verification_code!

    ActiveRecord::Base.transaction do
      email_verifier.reset!

      # Now we can register the user
      @auth_request = ::Authentication::Services::Authenticate.new params.permit(:email, :password)
      @auth_request.email_verified_at = Time.zone.now
      @auth_request.relying_party_id = relying_party&.id

      return unless @auth_request.valid?

      @auth_request.register!
      track_registration_step 'password_created'

      do_sign_in(@auth_request)

      flash[:slide_class] = 'a-slide-in-from-right'
      # Lets the confirm page play its account-created celebration once.
      flash[:registered] = true
      redirect_to confirm_path(login_configuration)
    end
  end

  # Where a session parked on verify_email should go once its code is
  # gone: the flow finished (possibly in another browser, via the mail
  # link) or the code expired. If the account now exists, land on the
  # password prompt instead of the start of the flow.
  def stale_flow_destination(extra = {})
    return confirm_path(login_configuration) if logged_in?

    configuration = registration_configuration(:email_verification_code)
    if ::Authentication::Services::Authenticate::Existing.known?(configuration[:email])
      verify_password_path(configuration.to_h.merge(extra))
    else
      login_path(configuration)
    end
  end

  # Funnel event, name + relying party only — never the email or any
  # other PII, in keeping with the product's no-personal-data stance.
  def track_registration_step(step, **properties)
    ahoy.track 'registration_step', { step: step, relying_party_id: relying_party&.id }.merge(properties)
  end

  # One 'mail_bounced' event per bounced mail a person is shown, not per
  # render: a reload of the bounce notice must not count twice. The
  # delivery token is unique per sent mail, so it is the natural key.
  def track_bounce_shown
    return if session[:bounce_shown_for] == @code.delivery_token

    session[:bounce_shown_for] = @code.delivery_token
    track_registration_step 'mail_bounced', reason: @code.bounce_reason
  end

  # The mail never left: our SMTP provider refused it or could not be
  # reached. The user sees the error, but without this nobody else does —
  # on 2026-11-13 a day of refused mail went unnoticed. Records the
  # error class and the SMTP reply code only; never the address, and
  # never the SMTP message (which usually quotes it).
  def report_mail_failure(error)
    smtp_code = error.message[/\A\d{3}/] if error.message
    details = { error: error.class.name.demodulize, smtp_code: smtp_code }.compact

    track_registration_step 'mail_failed', **details
    Rails.logger.warn "Verification mail not sent: #{details.map { |k, v| "#{k}=#{v}" }.join(' ')}"
    Airbrake.notify("Verification mail not sent: #{details.values.join(' ')}", details) if defined?(Airbrake)
  end

  def verify_email_verification_code!
    email_verifier.verify!(registration_configuration[:email_verification_code])
  end

  def email_verifier
    @email_verifier ||= Authentication::Services::PrepareEmailForValidation.new(
      email: registration_configuration[:email],
      relying_party: relying_party,
      login_configuration: login_configuration.to_h
    )
  end

  # The verify_email page shows the mail it is waiting for — this builds
  # the ACTUAL mail (same templates, subject and sender as the delivered
  # one), just with the code masked to its first character and a dummy
  # link token. Never delivered, only rendered.
  def mockup_mail
    return @mockup_mail if @mockup_mail

    code = email_verifier.verifier.code
    @mockup_mail = EmailVerificationMailer.with(
      email: registration_configuration[:email],
      code: code.first + '•' * (code.length - 1),
      relying_party_name: relying_party&.name,
      magic_link_token: 'mockup'
    ).verify_email
  end

  # The code in the params no longer matches — most likely a stale magic
  # link, or the code was regenerated in another tab. Send a fresh code
  # and let the user pick up from the verify_email step.
  def handle_stale_verification_code
    current_code = email_verifier.verifier
    if current_code.nil?
      # nothing to resend against — verify_email will route onwards
    elsif email_verifier.can_resend?
      email_verifier.generate_and_send_verification_code!(old_code: current_code.code)
      track_registration_step 'mail_sent', resend: true
      flash[:resent_code] = true
    else
      flash[:error] = I18n.t('too_many_codes_sent')
    end
    redirect_to verify_email_registrations_path(registration_configuration(:email_verification_code))
  end
end

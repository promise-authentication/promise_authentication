class PasswordsController < ApplicationController
  before_action :require_signed_id, only: :create

  layout 'authentication'

  # recover sends a mail (and is behind Turnstile); per address so nobody
  # can bury someone's inbox in recovery mails. create checks the current
  # password with Argon2.
  limit_requests 'recover_ip', to: 10, within: 15.minutes, only: :recover
  limit_requests 'recover_email', to: 5, within: 1.hour, only: :recover,
                                  by: -> { rate_limit_email_key(params[:email]) }
  limit_requests 'change', to: 10, within: 15.minutes, only: :create

  def create
    change_request = ::Authentication::Services::ChangePassword.new params.permit(:current_password, :new_password)
    change_request.user_id = current_user.id

    if change_request.valid?
      change_request.call

      cookies.encrypted.permanent[:vault_key_base64] = change_request.vault_key_base64

      redirect_to login_path
    else
      @current_password_message = if change_request.errors.include?(:current_password)
                                    change_request.errors.full_messages_for(:current_password).first
                                  else
                                    I18n.t('fill_both')
                                  end
      render action: 'edit'
    end
  rescue Authentication::Password::NotMatching
    @current_password_message = I18n.t('password_not_matching')
    render action: 'edit'
  end

  def recover
    pass_turnstile!

    email = params.fetch(:email)
    if email.blank?
      flash[:error] = I18n.t('fill_email')
      return render action: 'new'
    end

    args = params.permit(:email).merge({
                                         locale: I18n.locale,
                                         relying_party: relying_party
                                       })

    ::Authentication::Services::SendRecoveryMail.new(args).call
    track_sign_in_step 'recovery_requested'

    redirect_to wait_password_path(login_configuration)
  rescue TurnstileConcern::NotPassedError
    flash[:error] = I18n.t('fill_email')
    return render action: 'new'
  end
end

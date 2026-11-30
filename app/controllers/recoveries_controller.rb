class RecoveriesController < ApplicationController
  layout 'authentication'
  # Setting the new password costs Argon2 and re-encrypts the vault key.
  limit_requests 'ip', to: 10, within: 15.minutes, only: :create
  before_action :ensure_recoverable

  def index
  end

  def create
    if params[:new_password].blank?
      render action: :index
    else
      Authentication::Services::RecoverySetPassword.new(
        new_password: params[:new_password],
        token: params[:token_id]
      ).call!
      redirect_to login_path
    end
  rescue RbNaCl::CryptoError
    redirect_to login_path
  end

  private

  def ensure_recoverable
    recovery = Authentication::RecoveryToken.find_unexpired(params[:token_id])
    unless recovery.present?
      redirect_to root_path
    end
  end
end

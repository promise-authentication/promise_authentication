class AboutController < ApplicationController
  def welcome
  end

  def privacy
  end

  def open
  end

  def comparison
    @providers = {
      'Promise' => {
        sso: true,
        private: true,
        pseudonymous: true,
        decentralised: true,
        centralised: true,
        non_profit: true,
        nothing_to_learn: true,
        open_source: true,
      },
      'OpenID' => {
        sso: true,
        private: false,
        pseudonymous: false,
        decentralised: true,
        centralised: true,
        non_profit: true,
        nothing_to_learn: false,
        open_source: true,
      },
      'SQRL' => {
        sso: true,
        private: true,
        pseudonymous: true,
        decentralised: true,
        centralised: false,
        non_profit: true,
        nothing_to_learn: false,
        open_source: true,
      },
      'Google' => {
        sso: true,
        private: false,
        pseudonymous: false,
        decentralised: false,
        centralised: true,
        non_profit: false,
        nothing_to_learn: true,
        open_source: false,
      },
      'Facebook' => {
        sso: true,
        private: false,
        pseudonymous: false,
        decentralised: false,
        centralised: true,
        non_profit: false,
        nothing_to_learn: true,
        open_source: false,
      },
      'Apple' => {
        sso: true,
        private: false,
        pseudonymous: true,
        decentralised: false,
        centralised: true,
        non_profit: false,
        nothing_to_learn: true,
        open_source: false,
      },
      'Beyond Identity' => {
        sso: true,
        private: false,
        pseudonymous: nil,
        decentralised: false,
        centralised: true,
        non_profit: false,
        nothing_to_learn: false,
        open_source: false,
      },
      'Trusona' => {
        sso: true,
        private: false,
        pseudonymous: nil,
        decentralised: false,
        centralised: true,
        non_profit: false,
        nothing_to_learn: false,
        open_source: false,
      },
      'Auth0' => {
        sso: false,
        private: false,
        pseudonymous: true,
        decentralised: false,
        centralised: true,
        non_profit: false,
        nothing_to_learn: true,
        open_source: false,
      },
    }
    @order_of_providers = [
      "Promise",
      "OpenID",
      "SQRL",
      "Google",
      "Facebook",
      "Apple",
      "Beyond Identity",
      "Trusona",
      "Auth0",
    ]
    @order_of_attributes = %i[
      sso
      private
      nothing_to_learn
      non_profit
      pseudonymous
      open_source
      decentralised
      centralised
    ]
  end

  # Read-only: shows what is stored for the demo account, which
  # `rake about:demo_user` created. No sign-up, no token, no event here.
  def data
    @email = AboutDemo::EMAIL
    user_id, vault_key = AboutDemo.user_id_and_vault_key

    @vault_key = vault_key
    @personal_data = Authentication::Vault.personal_data(user_id, vault_key)
    @vault_content = Authentication::VaultContent.find(user_id)
    @vault_key_for_recovery = Authentication::VaultKeysForRecovery.find(user_id)
  rescue AboutDemo::NotSetUp
    render plain: 'The demo account is not set up.', status: :service_unavailable
  end
end

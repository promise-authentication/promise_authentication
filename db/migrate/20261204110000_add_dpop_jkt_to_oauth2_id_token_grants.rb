# The thumbprint of the device key a sign-in was started with (`dpop_jkt`,
# RFC 9449 §10). The exchange refuses any other key, so an id_token that
# leaks from the redirect URL is useless to whoever reads it.
class AddDpopJktToOauth2IdTokenGrants < ActiveRecord::Migration[8.0]
  def up
    # Grants live for minutes; none of the existing ones names a key.
    execute 'DELETE FROM oauth2_id_token_grants'
    add_column :oauth2_id_token_grants, :dpop_jkt, :string, null: false
  end

  def down
    remove_column :oauth2_id_token_grants, :dpop_jkt
  end
end

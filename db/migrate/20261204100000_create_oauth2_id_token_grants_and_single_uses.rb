# Server-side state for the token exchange (/oauth2/token).
#
# oauth2_id_token_grants: one row per id_token that may be exchanged. The
# exchange accepts a subject token only when its row exists, which is what
# makes "is this really an id_token from a sign-in?" a fact Promise knows
# instead of something it infers from the token.
#
# oauth2_single_uses: things that may happen once (an exchange of one
# id_token for one audience). A unique index makes the claim atomic across
# dynos, which a per-process cache is not.
#
# Both hold SHA-256 digests only and are swept once the rows have expired.
class CreateOauth2IdTokenGrantsAndSingleUses < ActiveRecord::Migration[8.0]
  def change
    create_table :oauth2_id_token_grants do |t|
      t.string :jti_digest, null: false
      t.string :relying_party_id, null: false
      t.datetime :expires_at, null: false
      t.datetime :created_at, null: false
    end
    add_index :oauth2_id_token_grants, :jti_digest, unique: true
    add_index :oauth2_id_token_grants, :expires_at

    create_table :oauth2_single_uses do |t|
      t.string :key_digest, null: false
      t.datetime :expires_at, null: false
      t.datetime :created_at, null: false
    end
    add_index :oauth2_single_uses, :key_digest, unique: true
    add_index :oauth2_single_uses, :expires_at
  end
end

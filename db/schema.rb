# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.0].define(version: 2026_12_04_110000) do
  create_table "ahoy_events", force: :cascade do |t|
    t.integer "visit_id"
    t.integer "user_id"
    t.string "name"
    t.text "properties"
    t.datetime "time"
    t.index ["name", "time"], name: "index_ahoy_events_on_name_and_time"
    t.index ["user_id"], name: "index_ahoy_events_on_user_id"
    t.index ["visit_id"], name: "index_ahoy_events_on_visit_id"
  end

  create_table "ahoy_visits", force: :cascade do |t|
    t.string "visit_token"
    t.string "visitor_token"
    t.integer "user_id"
    t.string "ip"
    t.text "user_agent"
    t.text "referrer"
    t.string "referring_domain"
    t.text "landing_page"
    t.string "browser"
    t.string "os"
    t.string "device_type"
    t.string "country"
    t.string "region"
    t.string "city"
    t.float "latitude"
    t.float "longitude"
    t.string "utm_source"
    t.string "utm_medium"
    t.string "utm_term"
    t.string "utm_content"
    t.string "utm_campaign"
    t.string "app_version"
    t.string "os_version"
    t.string "platform"
    t.datetime "started_at"
    t.index ["user_id"], name: "index_ahoy_visits_on_user_id"
    t.index ["visit_token"], name: "index_ahoy_visits_on_visit_token", unique: true
  end

  create_table "authentication_hashed_emails", id: :string, force: :cascade do |t|
    t.string "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "email_verified_at"
  end

  create_table "authentication_key_pairs", id: :string, force: :cascade do |t|
    t.string "public_key_base64"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "user_id"
    t.string "off_site_public_key_base64"
  end

  create_table "authentication_passwords", id: :string, force: :cascade do |t|
    t.binary "digest"
    t.binary "vault_key_salt"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "authentication_recovery_tokens", force: :cascade do |t|
    t.string "user_id"
    t.string "token"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token"], name: "index_authentication_recovery_tokens_on_token"
  end

  create_table "authentication_relying_party_emails", force: :cascade do |t|
    t.string "hashed_email"
    t.string "relying_party_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["hashed_email", "relying_party_id"], name: "lookup", unique: true
  end

  create_table "authentication_something_uniques", id: :string, force: :cascade do |t|
    t.string "color"
    t.string "character"
  end

  create_table "authentication_vault_contents", id: :string, force: :cascade do |t|
    t.binary "encrypted_personal_data"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "authentication_vault_keys_for_recoveries", id: :string, force: :cascade do |t|
    t.string "key_pair_id"
    t.text "vault_key_cipher_base64"
    t.text "recoverable_vault_key_cipher_base64"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "csp_violations", force: :cascade do |t|
    t.date "day", null: false
    t.string "directive", null: false
    t.string "blocked", null: false
    t.string "document_path", null: false
    t.string "source", default: "", null: false
    t.integer "count", default: 0, null: false
    t.index ["day", "directive", "blocked", "document_path", "source"], name: "index_csp_violations_uniqueness", unique: true
  end

  create_table "email_verification_codes", id: :string, force: :cascade do |t|
    t.string "code"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "resend_count", default: 0, null: false
    t.string "delivery_token"
    t.datetime "delivery_checked_at"
    t.datetime "bounced_at"
    t.string "bounce_reason"
    t.index ["delivery_token"], name: "index_email_verification_codes_on_delivery_token", unique: true
  end

  create_table "event_store_events", id: { type: :string, limit: 36 }, force: :cascade do |t|
    t.string "event_type", null: false
    t.binary "metadata"
    t.binary "data", null: false
    t.datetime "created_at", null: false
    t.index ["created_at"], name: "index_event_store_events_on_created_at"
    t.index ["event_type"], name: "index_event_store_events_on_event_type"
  end

  create_table "event_store_events_in_streams", force: :cascade do |t|
    t.string "stream", null: false
    t.integer "position"
    t.string "event_id", limit: 36, null: false
    t.datetime "created_at", null: false
    t.index ["created_at"], name: "index_event_store_events_in_streams_on_created_at"
    t.index ["stream", "event_id"], name: "index_event_store_events_in_streams_on_stream_and_event_id", unique: true
    t.index ["stream", "position"], name: "index_event_store_events_in_streams_on_stream_and_position", unique: true
  end

  create_table "magic_links", id: :string, force: :cascade do |t|
    t.string "hashed_email", null: false
    t.text "ciphertext", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["hashed_email"], name: "index_magic_links_on_hashed_email"
  end

  create_table "oauth2_id_token_grants", force: :cascade do |t|
    t.string "jti_digest", null: false
    t.string "relying_party_id", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.string "dpop_jkt", null: false
    t.index ["expires_at"], name: "index_oauth2_id_token_grants_on_expires_at"
    t.index ["jti_digest"], name: "index_oauth2_id_token_grants_on_jti_digest", unique: true
  end

  create_table "oauth2_single_uses", force: :cascade do |t|
    t.string "key_digest", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["expires_at"], name: "index_oauth2_single_uses_on_expires_at"
    t.index ["key_digest"], name: "index_oauth2_single_uses_on_key_digest", unique: true
  end

  create_table "statistics_sign_in_events", force: :cascade do |t|
    t.string "token_id"
    t.string "relying_party_id"
    t.string "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["relying_party_id"], name: "index_statistics_sign_in_events_on_relying_party_id"
  end

  create_table "trust_certificates", force: :cascade do |t|
    t.text "public_key"
    t.text "private_key"
    t.datetime "expires_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_trust_certificates_on_expires_at"
  end
end

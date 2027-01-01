# frozen_string_literal: true

class CreateWebauthnCredentials < ActiveRecord::Migration[8.1]
  # Passkey IDs and the user IDs saved in passkeys are case-sensitive, our default collation is not.
  CASE_SENSITIVE_COLLATION = "ascii_bin"

  # The WebAuthn spec allows IDs of up to 1023 bytes, which is 1364 characters in base64.
  MAX_EXTERNAL_ID_LENGTH = 1364

  def change
    # devise-webauthn requires all of these columns, even the ones we don't read.
    create_table :webauthn_credentials do |t|
      t.references :user, null: false, foreign_key: true
      t.string :external_id, null: false, limit: MAX_EXTERNAL_ID_LENGTH, collation: CASE_SENSITIVE_COLLATION, index: { unique: true }
      t.string :name, null: false
      t.text :public_key, null: false
      t.bigint :sign_count, null: false
      t.integer :authentication_factor, null: false
      t.boolean :discoverable, null: false, default: false
      t.boolean :uv_initialized, null: false, default: false

      t.timestamps
    end

    change_table :users, bulk: true do |t|
      t.string :webauthn_id, after: :otp_secret, collation: CASE_SENSITIVE_COLLATION, index: { unique: true }
    end
  end
end

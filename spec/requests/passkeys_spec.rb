# frozen_string_literal: true

require "rails_helper"
require "webauthn/fake_client"

RSpec.describe "passkeys" do
  let(:user) { create(:user) }
  let(:client) { WebAuthn::FakeClient.new(EnvConfig.ROOT_URL) }

  def sign_in_with_password(user)
    post user_session_path, params: { user: { login: user.email, password: user.password } }
  end

  def registration_challenge
    post user_passkey_registration_options_path
    response.parsed_body["challenge"]
  end

  def authentication_challenge
    post user_passkey_authentication_options_path
    response.parsed_body["challenge"]
  end

  def create_passkey(client, challenge: registration_challenge)
    credential = client.create(challenge: challenge, user_verified: true)
    post user_passkeys_path, params: { name: "My phone", public_key_credential: credential.to_json }
  end

  def passkey_response(challenge: authentication_challenge)
    user_handle = WebAuthn.configuration.encoder.decode(user.reload.webauthn_id)
    client.get(challenge: challenge, user_handle: user_handle, user_verified: true).to_json
  end

  def expect_signed_in
    get profile_edit_path
    expect(response).to be_successful
  end

  def expect_signed_out
    get profile_edit_path
    expect(response).to redirect_to new_user_session_path
  end

  describe "adding a passkey" do
    before { sign_in_with_password(user) }

    it "saves the passkey and labels it with the user's email" do
      post user_passkey_registration_options_path
      expect(response.parsed_body.dig("user", "name")).to eq user.email

      create_passkey(client)

      expect(response).to redirect_to profile_edit_path(section: "2fa")
      expect(user.passkeys.pluck(:name)).to eq ["My phone"]
    end

    it "rejects a passkey created on another website" do
      create_passkey(WebAuthn::FakeClient.new("https://example.com"))

      expect(user.passkeys).to be_empty
    end

    it "requires a recent authentication" do
      challenge = registration_challenge

      travel_to 11.minutes.from_now do
        post user_passkey_registration_options_path
        expect(response).to redirect_to profile_edit_path(section: "2fa-check")

        create_passkey(client, challenge: challenge)
        expect(response).to redirect_to profile_edit_path(section: "2fa-check")
        expect(user.passkeys).to be_empty
      end
    end
  end

  describe "deleting a passkey" do
    before do
      sign_in_with_password(user)
      create_passkey(client)
    end

    it "deletes the passkey" do
      delete user_passkey_path(user.passkeys.first)

      expect(user.passkeys).to be_empty
    end

    it "requires a recent authentication" do
      travel_to 11.minutes.from_now do
        delete user_passkey_path(user.passkeys.first)

        expect(response).to redirect_to profile_edit_path(section: "2fa-check")
        expect(user.passkeys.size).to eq 1
      end
    end

    it "does not delete the passkey of another user" do
      other_user = create(:user)
      delete destroy_user_session_path
      sign_in_with_password(other_user)

      expect { delete user_passkey_path(user.passkeys.first) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(user.passkeys.size).to eq 1
    end
  end

  describe "signing in" do
    before do
      sign_in_with_password(user)
      create_passkey(client)
      delete destroy_user_session_path
    end

    it "signs in and counts as a recent authentication" do
      post user_session_path, params: { public_key_credential: passkey_response }

      expect_signed_in
      post profile_enable_2fa_path
      expect(user.reload).to be_two_factor_enabled
    end

    it "does not accept the same response twice" do
      credential = passkey_response
      post user_session_path, params: { public_key_credential: credential }
      delete destroy_user_session_path

      post user_session_path, params: { public_key_credential: credential }

      expect_signed_out
    end

    it "does not accept a passkey after the account was anonymized" do
      credential = passkey_response
      user.anonymize

      post user_session_path, params: { public_key_credential: credential }

      expect_signed_out
    end

    context "with 2FA" do
      let(:user_params) { { login: user.email, password: user.password } }

      before { user.update!(otp_required_for_login: true, otp_secret: User.generate_otp_secret) }

      it "does not ask for a 2FA code" do
        post user_session_path, params: { public_key_credential: passkey_response }

        expect_signed_in
      end

      it "can use a passkey instead of the 2FA code after the password step" do
        post user_session_path, params: { user: user_params }
        expect(response.body).to include "Enter your two-factor authentication code"

        post user_session_path, params: { public_key_credential: passkey_response }

        expect_signed_in
        expect(session[:otp_user_id]).to be_nil
      end

      it "still requires the 2FA code when the passkey is wrong" do
        credential = passkey_response(challenge: WebAuthn::Credential.options_for_get.challenge)
        authentication_challenge

        post user_session_path, params: { user: user_params, public_key_credential: credential }

        expect_signed_out
      end

      it "still requires the 2FA code when the passkey is malformed" do
        authentication_challenge

        post user_session_path, params: { user: user_params, public_key_credential: "invalid" }

        expect_signed_out
      end
    end
  end
end

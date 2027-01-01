# frozen_string_literal: true

require "rails_helper"
require "webauthn/fake_client"

RSpec.describe "passkeys" do
  let(:passkey_owner) { create(:user) }
  let(:fake_browser) { WebAuthn::FakeClient.new(EnvConfig.ROOT_URL) }

  def sign_in_with_password(signing_in_user)
    post user_session_path, params: { user: { login: signing_in_user.email, password: signing_in_user.password } }
  end

  def request_registration_challenge
    post user_passkey_registration_options_path
    response.parsed_body["challenge"]
  end

  def request_authentication_challenge
    post user_passkey_authentication_options_path
    response.parsed_body["challenge"]
  end

  def create_passkey(browser, challenge: request_registration_challenge)
    credential = browser.create(challenge: challenge, user_verified: true)
    post user_passkeys_path, params: { name: "My phone", public_key_credential: credential.to_json }
  end

  def passkey_credential_json(challenge: request_authentication_challenge)
    user_handle = WebAuthn.configuration.encoder.decode(passkey_owner.reload.webauthn_id)
    fake_browser.get(challenge: challenge, user_handle: user_handle, user_verified: true).to_json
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
    before { sign_in_with_password(passkey_owner) }

    it "saves the passkey and labels it with the user's email" do
      post user_passkey_registration_options_path
      expect(response.parsed_body.dig("user", "name")).to eq passkey_owner.email

      create_passkey(fake_browser)

      expect(response).to redirect_to profile_edit_path(section: "2fa")
      expect(passkey_owner.passkeys.pluck(:name)).to eq ["My phone"]
    end

    it "rejects a passkey created on another website" do
      create_passkey(WebAuthn::FakeClient.new("https://example.com"))

      expect(passkey_owner.passkeys).to be_empty
    end

    it "requires a recent authentication" do
      challenge = request_registration_challenge

      travel ApplicationController::RECENT_AUTHENTICATION_DURATION + 1.minute do
        post user_passkey_registration_options_path
        expect(response).to redirect_to profile_edit_path(section: "2fa-check")

        create_passkey(fake_browser, challenge: challenge)
        expect(response).to redirect_to profile_edit_path(section: "2fa-check")
        expect(passkey_owner.passkeys).to be_empty
      end
    end
  end

  describe "deleting a passkey" do
    before do
      sign_in_with_password(passkey_owner)
      create_passkey(fake_browser)
    end

    it "deletes the passkey" do
      delete user_passkey_path(passkey_owner.passkeys.first)

      expect(passkey_owner.passkeys).to be_empty
    end

    it "requires a recent authentication" do
      travel ApplicationController::RECENT_AUTHENTICATION_DURATION + 1.minute do
        delete user_passkey_path(passkey_owner.passkeys.first)

        expect(response).to redirect_to profile_edit_path(section: "2fa-check")
        expect(passkey_owner.passkeys.size).to eq 1
      end
    end

    it "does not delete the passkey of another user" do
      other_user = create(:user)
      delete destroy_user_session_path
      sign_in_with_password(other_user)

      expect { delete user_passkey_path(passkey_owner.passkeys.first) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(passkey_owner.passkeys.size).to eq 1
    end
  end

  describe "signing in" do
    before do
      sign_in_with_password(passkey_owner)
      create_passkey(fake_browser)
      delete destroy_user_session_path
    end

    it "signs in and counts as a recent authentication" do
      post user_session_path, params: { public_key_credential: passkey_credential_json }

      expect_signed_in
      post profile_enable_2fa_path
      expect(passkey_owner.reload).to be_two_factor_enabled
    end

    it "does not accept the same response twice" do
      credential_json = passkey_credential_json
      post user_session_path, params: { public_key_credential: credential_json }
      delete destroy_user_session_path

      post user_session_path, params: { public_key_credential: credential_json }

      expect_signed_out
    end

    it "does not accept a passkey after the account was anonymized" do
      credential_json = passkey_credential_json
      expect(passkey_owner.anonymize).to be true

      post user_session_path, params: { public_key_credential: credential_json }

      expect_signed_out
    end

    context "with 2FA" do
      let(:user_params) { { login: passkey_owner.email, password: passkey_owner.password } }

      # Enable 2FA only now: the setup above signs in with just a password, which 2FA would block.
      before { passkey_owner.update!(otp_required_for_login: true, otp_secret: User.generate_otp_secret) }

      it "does not ask for a 2FA code" do
        post user_session_path, params: { public_key_credential: passkey_credential_json }

        expect_signed_in
      end

      it "can use a passkey instead of the 2FA code after the password step" do
        post user_session_path, params: { user: user_params }
        expect(response.body).to include "Enter your two-factor authentication code"

        post user_session_path, params: { public_key_credential: passkey_credential_json }

        expect_signed_in
        expect(session[:otp_user_id]).to be_nil
      end

      it "still requires the 2FA code when the passkey is wrong" do
        unknown_challenge = WebAuthn::Credential.options_for_get.challenge
        credential_json = passkey_credential_json(challenge: unknown_challenge)
        request_authentication_challenge

        post user_session_path, params: { user: user_params, public_key_credential: credential_json }

        expect_signed_out
      end

      it "still requires the 2FA code when the passkey is malformed" do
        request_authentication_challenge

        post user_session_path, params: { user: user_params, public_key_credential: "invalid" }

        expect_signed_out
      end
    end
  end
end

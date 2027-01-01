# frozen_string_literal: true

class Accounts::PasskeyRegistrationOptionsController < Devise::PasskeyRegistrationOptionsController
  # Ask users to confirm their identity before the browser saves a passkey.
  # The same check in Accounts::PasskeysController only runs afterwards.
  before_action :check_recent_authentication
end

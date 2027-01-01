# frozen_string_literal: true

class Accounts::PasskeysController < Devise::PasskeysController
  before_action :check_recent_authentication

  # devise-webauthn always adds this route, but our form is in the 2FA tab.
  def new
    redirect_to after_update_path
  end

  private

    def after_update_path
      profile_edit_path(section: "2fa")
    end
end

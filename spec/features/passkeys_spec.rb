# frozen_string_literal: true

require "rails_helper"

# The browser needs to reach Rails on `localhost`, which is not possible when it runs in its own container.
RSpec.feature "Passkeys", :js, if: Capybara.run_server do
  let(:passkey_owner) { create(:user) }

  # Browsers refuse passkeys on IP addresses, and Capybara serves the app from 127.0.0.1 by default.
  around do |example|
    original_app_host = Capybara.app_host
    original_always_include_port = Capybara.always_include_port
    Capybara.app_host = "http://localhost"
    Capybara.always_include_port = true
    example.run
  ensure
    Capybara.app_host = original_app_host
    Capybara.always_include_port = original_always_include_port
  end

  before do
    allow(WebAuthn.configuration.relying_party).to receive_messages(
      id: "localhost",
      allowed_origins: ["http://localhost:#{page.server.port}"],
    )
  end

  # Without a fake authenticator, the browser would wait for a real device.
  # The commands and options below come from https://chromedevtools.github.io/devtools-protocol/tot/WebAuthn/
  def add_virtual_authenticator
    page.driver.with_playwright_page do |playwright_page|
      cdp_session = playwright_page.context.new_cdp_session(playwright_page)
      cdp_session.send_message("WebAuthn.enable")
      cdp_session.send_message(
        "WebAuthn.addVirtualAuthenticator",
        params: {
          options: {
            protocol: "ctap2",
            transport: "internal",
            hasResidentKey: true,
            hasUserVerification: true,
            isUserVerified: true,
          },
        },
      )
    end
  end

  # Simulates a user who closes the next passkey prompt: browsers throw a NotAllowedError in that case.
  def close_next_passkey_prompt
    page.execute_script(<<~JS)
      const originalGet = navigator.credentials.get;
      navigator.credentials.get = async () => {
        navigator.credentials.get = originalGet;
        document.body.dataset.promptClosed = true;
        throw new DOMException('', 'NotAllowedError');
      };
    JS
  end

  it "can add a passkey, sign in with it and delete it" do
    visit "/users/sign_in"
    add_virtual_authenticator
    fill_in "Email", with: passkey_owner.email
    fill_in "user[password]", with: passkey_owner.password
    click_button "Sign in", exact: true
    expect(page).to have_text "Signed in successfully"

    visit "/profile/edit?section=2fa"
    fill_in "Passkey name", with: "My phone"
    click_button "Add a passkey"
    expect(page).to have_text "Your passkey was added."
    expect(page).to have_text "My phone"

    page.driver.with_playwright_page { it.context.clear_cookies }
    visit "/users/sign_in"
    close_next_passkey_prompt
    click_button "Sign in with a passkey"
    expect(page).to have_css "body[data-prompt-closed]"
    click_button "Sign in with a passkey"
    expect(page).to have_text "Signed in successfully"

    visit "/profile/edit?section=2fa"
    accept_confirm { click_link "Delete" }
    expect(page).to have_text "Your passkey was deleted."
    expect(passkey_owner.passkeys).to be_empty
  end
end

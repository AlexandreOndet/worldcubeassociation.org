# frozen_string_literal: true

WebAuthn.configure do |config|
  config.rp_name = "World Cube Association"
  config.allowed_origins = [EnvConfig.ROOT_URL]

  # Changing the `rp_id` of the live site would make every existing passkey unusable.
  # It leaves out `www` so that passkeys can also work on our other subdomains.
  config.rp_id = "worldcubeassociation.org" if EnvConfig.WCA_LIVE_SITE?
end

# Each passkey request must only be accepted once. Our sessions can't guarantee that because they live in a cookie.
# Development uses the session anyway because its cache is off by default.
Devise::Webauthn.challenge_store = :cache unless Rails.env.development?

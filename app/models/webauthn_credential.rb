# frozen_string_literal: true

class WebauthnCredential < ApplicationRecord
  belongs_to :user

  validates :external_id, presence: true, uniqueness: true
  validates :name, :public_key, :sign_count, presence: true

  # devise-webauthn requires this enum and the `passkey` scope.
  enum :authentication_factor, { first_factor: 0, second_factor: 1 }

  scope :passkey, -> { first_factor }
end

# frozen_string_literal: true

# A buyer from the workspace's stores (design specifications/11-12), matched
# across stores by email. Email, name and responses are encrypted; the email
# digest finds a customer without decrypting.
class Customer < ApplicationRecord
  belongs_to :workspace
  has_many :store_customers, dependent: :delete_all
  has_many :store_orders, dependent: :nullify

  serialize :responses, coder: JSON
  encrypts :email, :name, :responses

  # HMAC-SHA-256 of the trimmed, lower-case email, keyed from the
  # application's secret; nil without an email.
  def self.digest(email)
    normalized = email.to_s.strip.downcase
    return nil if normalized.empty?

    OpenSSL::HMAC.digest("SHA256", Rails.application.key_generator.generate_key("signalcraft/customer-email", 32), normalized)
  end
end

#
# ============================================================================
# GLOSSARY: Customer
# ============================================================================
#
# Customer (this file)
#   Associations              belongs_to :workspace, has_many :store_customers, has_many :store_orders
#   self.digest(email)        HMAC-SHA-256 of the trimmed, lower-case email, keyed from the application's
#                             secret; nil without an email.

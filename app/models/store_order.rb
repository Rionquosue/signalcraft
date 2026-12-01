# frozen_string_literal: true

# An imported order, with its buyer and their checkout answers (04; 09, Orders
# and profit; 11-12).
class StoreOrder < ApplicationRecord
  belongs_to :workspace
  belongs_to :store_account
  belongs_to :customer, optional: true
  has_many :store_order_items, dependent: :delete_all

  # The buyer's checkout answers (11-12), encrypted.
  serialize :responses, coder: JSON
  encrypts :responses

  string_enum :status, %w[completed refunded partially_refunded]
end

#
# ============================================================================
# GLOSSARY: StoreOrder
# ============================================================================
#
# StoreOrder (this file)
#   Associations              belongs_to :workspace, belongs_to :store_account, belongs_to :customer,
#                             has_many :store_order_items
#   status (string_enum)

# frozen_string_literal: true

# An imported order without buyer personal data (04; 09, Orders and profit).
class StoreOrder < ApplicationRecord
  belongs_to :workspace
  belongs_to :store_account
  has_many :store_order_items, dependent: :delete_all

  string_enum :status, %w[completed refunded partially_refunded]
end

#
# ============================================================================
# GLOSSARY: StoreOrder
# ============================================================================
#
# StoreOrder (this file)
#   Associations              belongs_to :workspace, belongs_to :store_account, has_many :store_order_items
#   status (string_enum)

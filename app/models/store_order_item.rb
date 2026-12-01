# frozen_string_literal: true

class StoreOrderItem < ApplicationRecord
  self.primary_key = %i[store_order_id store_product_id]

  belongs_to :store_order
  belongs_to :store_product

  # License keys sold with this product in the order (11-12), encrypted.
  serialize :license_keys, coder: JSON
  encrypts :license_keys
end

#
# ============================================================================
# GLOSSARY: StoreOrderItem
# ============================================================================
#
# StoreOrderItem (this file)
#   Associations              belongs_to :store_order, belongs_to :store_product

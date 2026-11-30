# frozen_string_literal: true

class StoreOrderItem < ApplicationRecord
  self.primary_key = %i[store_order_id store_product_id]

  belongs_to :store_order
  belongs_to :store_product
end

#
# ============================================================================
# GLOSSARY: StoreOrderItem
# ============================================================================
#
# StoreOrderItem (this file)
#   Associations              belongs_to :store_order, belongs_to :store_product

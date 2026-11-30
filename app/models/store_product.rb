# frozen_string_literal: true

class StoreProduct < ApplicationRecord
  belongs_to :workspace
  belongs_to :store_account
end

#
# ============================================================================
# GLOSSARY: StoreProduct
# ============================================================================
#
# StoreProduct (this file)
#   Associations              belongs_to :workspace, belongs_to :store_account

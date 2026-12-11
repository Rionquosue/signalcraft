# frozen_string_literal: true

# A customer's identity at one store (design specifications/11-12): the
# store's customer ID and their encrypted username there.
class StoreCustomer < ApplicationRecord
  belongs_to :customer
  belongs_to :store_account

  encrypts :username
end

#
# ============================================================================
# GLOSSARY: StoreCustomer
# ============================================================================
#
# StoreCustomer (this file)
#   Associations              belongs_to :customer, belongs_to :store_account

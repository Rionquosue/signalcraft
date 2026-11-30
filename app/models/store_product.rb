# frozen_string_literal: true

class StoreProduct < ApplicationRecord
  belongs_to :workspace
  belongs_to :store_account
end

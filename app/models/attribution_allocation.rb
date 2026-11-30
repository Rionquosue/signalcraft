# frozen_string_literal: true

class AttributionAllocation < ApplicationRecord
  belongs_to :workspace
  belongs_to :store_order
  belongs_to :social_account, optional: true
  belongs_to :tracked_link, optional: true
  belongs_to :attribution_code, optional: true

  string_enum :attribution_method, %w[code click_share unattributed]
end

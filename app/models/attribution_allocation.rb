# frozen_string_literal: true

class AttributionAllocation < ApplicationRecord
  belongs_to :workspace
  belongs_to :store_order
  belongs_to :social_account, optional: true
  belongs_to :tracked_link, optional: true
  belongs_to :attribution_code, optional: true

  string_enum :attribution_method, %w[code click_share unattributed]
end

#
# ============================================================================
# GLOSSARY: AttributionAllocation
# ============================================================================
#
# AttributionAllocation (this file)
#   Associations              belongs_to :workspace, belongs_to :store_order, belongs_to :social_account,
#                             belongs_to :tracked_link, belongs_to :attribution_code
#   attribution_method (string_enum)

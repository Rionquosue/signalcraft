# frozen_string_literal: true

# A store code linked to one social account, for exact attribution (02-8; 09).
class AttributionCode < ApplicationRecord
  belongs_to :workspace
  belongs_to :store_account
  belongs_to :social_account

  string_enum :kind, %w[discount affiliate]

  scope :active, -> { where(archived_at: nil) }
end

#
# ============================================================================
# GLOSSARY: AttributionCode
# ============================================================================
#
# AttributionCode (this file)
#   Associations              belongs_to :workspace, belongs_to :store_account, belongs_to :social_account
#   kind (string_enum)
#   active (scope)

# frozen_string_literal: true

# A manual monthly cost for an account, a platform or the whole workspace (09).
class CostEntry < ApplicationRecord
  belongs_to :workspace
  belongs_to :social_account, optional: true
  belongs_to :creator, class_name: "User", foreign_key: :created_by, optional: true

  validates :amount_minor, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :currency, format: { with: /\A[A-Z]{3}\z/ }
end

#
# ============================================================================
# GLOSSARY: CostEntry
# ============================================================================
#
# CostEntry (this file)
#   Associations              belongs_to :workspace, belongs_to :social_account, belongs_to :creator

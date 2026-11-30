# frozen_string_literal: true

# A Rails-issued token a pull-mode relay presents (design specifications/10,
# Authentication). Only its digest is stored; it is bound to one link.
class IntegrationToken < ApplicationRecord
  include DigestedToken

  belongs_to :workspace
  belongs_to :creator, class_name: "User", foreign_key: :created_by, optional: true

  scope :active, -> { where(revoked_at: nil) }
end

#
# ============================================================================
# GLOSSARY: IntegrationToken
# ============================================================================
#
# IntegrationToken (this file)
#   Associations              belongs_to :workspace, belongs_to :creator
#   active (scope)

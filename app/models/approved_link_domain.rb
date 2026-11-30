# frozen_string_literal: true

# A non-store destination an owner allows tracked links to point at
# (design specifications/09, Tracked links).
class ApprovedLinkDomain < ApplicationRecord
  self.primary_key = %i[workspace_id domain]

  belongs_to :workspace
  belongs_to :creator, class_name: "User", foreign_key: :created_by, optional: true

  normalizes :domain, with: ->(domain) { domain.to_s.strip.downcase.delete_prefix("www.") }
  validates :domain, format: { with: /\A[a-z0-9-]+(\.[a-z0-9-]+)+\z/, message: "must be a host name such as example.com" }
end

#
# ============================================================================
# GLOSSARY: ApprovedLinkDomain
# ============================================================================
#
# ApprovedLinkDomain (this file)
#   Associations              belongs_to :workspace, belongs_to :creator

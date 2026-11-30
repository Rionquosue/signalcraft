# frozen_string_literal: true

# One request to post one target to one relay destination (design
# specifications/10, Data in Rails).
class RelayDelivery < ApplicationRecord
  belongs_to :publish_attempt
  belongs_to :social_account
  has_many :relay_media_grants, dependent: :delete_all

  string_enum :mode, %w[push pull], prefix: true
  string_enum :status, %w[due leased queued sending delivered failed unknown cancelled]
end

#
# ============================================================================
# GLOSSARY: RelayDelivery
# ============================================================================
#
# RelayDelivery (this file)
#   Associations              belongs_to :publish_attempt, belongs_to :social_account, has_many
#                             :relay_media_grants
#   mode (string_enum)
#   status (string_enum)

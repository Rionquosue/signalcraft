# frozen_string_literal: true

# One redirect through a tracked link (design specifications/09, Click
# logging). No IP address, cookie or full referrer is stored.
class LinkClick < ApplicationRecord
  belongs_to :tracked_link

  string_enum :bot_reason, %w[known_agent not_browser publish_burst], prefix: :bot, validate: { allow_nil: true }
end

#
# ============================================================================
# GLOSSARY: LinkClick
# ============================================================================
#
# LinkClick (this file)
#   Associations              belongs_to :tracked_link
#   bot_reason (string_enum)

# frozen_string_literal: true

class WebhookEvent < ApplicationRecord
  belongs_to :webhook_endpoint
  belongs_to :store_account, optional: true

  string_enum :outcome, %w[queued ignored failed]
end

#
# ============================================================================
# GLOSSARY: WebhookEvent
# ============================================================================
#
# WebhookEvent (this file)
#   Associations              belongs_to :webhook_endpoint, belongs_to :store_account
#   outcome (string_enum)

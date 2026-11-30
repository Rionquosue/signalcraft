# frozen_string_literal: true

class Current < ActiveSupport::CurrentAttributes
  attribute :session, :request_id, :ip_address
  delegate :user, to: :session, allow_nil: true
end

#
# ============================================================================
# GLOSSARY: Current
# ============================================================================
#
# Current (this file)
#   session, request_id, ip_address (attributes)
#   (no methods)

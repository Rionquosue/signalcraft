# frozen_string_literal: true

# One request to post one target to one relay destination (design
# specifications/10, Data in Rails).
class RelayDelivery < ApplicationRecord
  belongs_to :publish_attempt
  belongs_to :social_account
  has_many :relay_media_grants, dependent: :delete_all

  string_enum :mode, %w[push pull], prefix: true
  string_enum :status, %w[due leased queued sending delivered failed unknown cancelled]

  # Wakes a relay waiting on this link (11-8). Sent on commit, so the waiter
  # can see the delivery when it looks.
  after_commit :notify_waiters, if: -> { mode_pull? && due? && (previously_new_record? || saved_change_to_status?) }

  def notify_waiters
    self.class.connection.execute("NOTIFY relay_due, #{self.class.connection.quote(link_id.to_s)}")
  end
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
#   notify_waiters

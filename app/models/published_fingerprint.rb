# frozen_string_literal: true

class PublishedFingerprint < ApplicationRecord
  self.primary_key = "publish_attempt_id"

  belongs_to :publish_attempt
  belongs_to :workspace
  belongs_to :social_account

  scope :confirmed, -> {
    joins(publish_attempt: :post_target)
      .where(publish_attempts: { state: "published" }, post_targets: { state: "published" })
  }

  def self.record!(attempt, additional_hashes: [])
    target = attempt.post_target
    hashes = Array(attempt.snapshot["media"]).filter_map { |item| item["sha256"] }
    hashes.concat(additional_hashes).uniq!
    upsert({ publish_attempt_id: attempt.id, workspace_id: target.workspace_id,
             social_account_id: target.social_account_id, plugin_id: target.social_account.plugin_id,
             text_digest: Publishing::RepostReview.text_digest(attempt.snapshot["text"]), media_hashes: hashes },
           unique_by: :publish_attempt_id)
  end
end

# GLOSSARY: PublishedFingerprint
#   Associations             belongs_to :publish_attempt, belongs_to :workspace, belongs_to :social_account
#   confirmed                Index entries backed by a confirmed publication.
#   record!(attempt, additional_hashes:)  Indexes original and prepared media.

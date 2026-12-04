# frozen_string_literal: true

# The shared draft. Each destination is a PostTarget with its own schedule,
# state and optional overrides (design specifications/02, Scheduling semantics).
class Post < ApplicationRecord
  belongs_to :workspace
  belongs_to :creator, class_name: "User", foreign_key: :created_by, optional: true
  belongs_to :updater, class_name: "User", foreign_key: :updated_by, optional: true
  has_many :post_media, -> { order(:position) }, class_name: "PostMedia", dependent: :destroy, inverse_of: :post
  has_many :post_targets, dependent: :restrict_with_error

  validates :body, length: { maximum: 20_000 }

  scope :active, -> { where(archived_at: nil) }

  class NotArchivable < StandardError
    def initialize = super("Unschedule or cancel this post's publications before archiving it.")
  end

  # Target states that leave nothing to send or settle.
  SETTLED_STATES = %w[draft published failed cancelled].freeze

  def archived? = archived_at.present?

  # Whether nothing is scheduled, sending or waiting on the person.
  def archivable? = post_targets.where.not(state: SETTLED_STATES).none?

  # Hides the post from Drafts, and its cancelled publications from History.
  # Draft publications stay drafts, so restoring brings it all back.
  def archive!(by:)
    transaction do
      lock!
      raise NotArchivable unless archivable?

      update!(archived_at: Time.current, updater: by)
      AuditEvent.record!(action: "post.archived", actor: by, workspace: workspace, subject: self)
    end
  end

  def restore!(by:)
    transaction do
      lock!
      update!(archived_at: nil, updater: by)
      AuditEvent.record!(action: "post.restored", actor: by, workspace: workspace, subject: self)
    end
  end

  # Editing the shared draft bumps the post revision and the revision of every
  # target that still inherits the shared text, so in-flight publications
  # notice the change. Targets with their own text are untouched.
  def update_shared_body!(new_body, by:)
    transaction do
      lock!
      update!(body: new_body, revision: revision + 1, updater: by)
      post_targets.inheriting_body.editable.find_each { |target| target.bump_revision!(by: by) }
    end
  end

  MAX_MEDIA = 20

  # Replaces the shared media with `items` ({media_asset:, alt_text:}, in
  # order). Only ready originals of this workspace can be attached. Targets
  # with their own media are untouched, like the shared text.
  def update_shared_media!(items, by:)
    raise ArgumentError, "at most #{MAX_MEDIA} media items" if items.size > MAX_MEDIA
    unless items.all? { |item| item[:media_asset].workspace_id == workspace_id && item[:media_asset].ready? }
      raise ArgumentError, "only ready media from this workspace can be attached"
    end

    transaction do
      lock!
      post_media.delete_all
      items.each_with_index do |item, position|
        post_media.create!(workspace_id: workspace_id, media_asset: item[:media_asset],
                           alt_text: item[:alt_text].presence, position: position)
      end
      update!(revision: revision + 1, updater: by)
      post_targets.where(media_overridden: false).editable.find_each { |target| target.bump_revision!(by: by) }
    end
  end
end

#
# ============================================================================
# GLOSSARY: Post
# ============================================================================
#
# Post (this file)
#   Associations              belongs_to :workspace, belongs_to :creator, belongs_to :updater, has_many
#                             :post_media, has_many :post_targets
#   active (scope)
#   NotArchivable             Raised when a publication is still scheduled, sending or waiting on the person.
#   SETTLED_STATES            Target states that leave nothing to send or settle.
#   archived?
#   archivable?               Whether nothing is scheduled, sending or waiting on the person.
#   archive!(by:)             Hides the post from Drafts, and its cancelled publications from History.
#   restore!(by:)
#   update_shared_body!(new_body, by:)  Editing the shared draft bumps the post revision and the revision of
#                             every target that still inherits the shared text, so in-flight publications notice
#                             the change.
#   MAX_MEDIA
#   update_shared_media!(items, by:)  Replaces the shared media with `items` ({media_asset:, alt_text:}, in
#                             order).

# frozen_string_literal: true

# One workspace's index entry for a file in the media library, original or
# modified version (design specifications/02, Media library; 07 for protection).
class MediaAsset < ApplicationRecord
  STATES = %w[uploading uploaded validating ready rejected failed expired].freeze

  belongs_to :workspace
  belongs_to :source_asset, class_name: "MediaAsset", optional: true
  belongs_to :uploader, class_name: "User", foreign_key: :uploaded_by, optional: true
  belongs_to :protection_declarer, class_name: "User", foreign_key: :protection_declared_by, optional: true
  has_many :variants, class_name: "MediaAsset", foreign_key: :source_asset_id, dependent: :restrict_with_error,
                      inverse_of: :source_asset
  has_many :media_chunks, -> { order(:seq) }, dependent: :delete_all
  has_many :processing_requests, foreign_key: :source_asset_id, inverse_of: :source_asset, dependent: :restrict_with_error
  has_one :upload_session, dependent: :destroy
  has_many :targets, class_name: "MediaAssetTarget", dependent: :delete_all

  string_enum :kind, %w[original variant]
  string_enum :state, STATES
  string_enum :media_kind, %w[image video audio], prefix: :media, validate: { allow_nil: true }

  validates :byte_size, numericality: { only_integer: true, in: 1..268_435_456 }
  validates :original_filename, length: { maximum: 255 }

  # The file's name in the library, for display.
  def file_name = library_path && File.basename(library_path)

  def missing? = missing_at.present?

  # Whether a draft or scheduled post uses this file or one of its versions.
  def post_media_in_use?
    ids = [id, *variants.ids]
    editable = PostTarget::EDITABLE_STATES
    PostMedia.joins(post: :post_targets).where(media_asset_id: ids, post_targets: { state: editable }).exists? ||
      PostTargetMedia.joins(:post_target).where(media_asset_id: ids, post_targets: { state: editable }).exists?
  end

  # The author's statement that this image was protected against AI training
  # before upload (design specifications/07). Refused for video, for variants,
  # and while variants exist (the database enforces the same rules).
  def declare_protection!(by:, tool: nil)
    raise ArgumentError, "only original images can be declared protected" unless original? && (media_kind.nil? || media_image?)
    raise ArgumentError, "remove this image's adjusted copies first" if variants.exists?

    update!(protection_declared: true, protection_tool: tool.presence, protection_declarer: by,
            protection_declared_at: Time.current)
  end

  def withdraw_protection!
    update!(protection_declared: false, protection_tool: nil, protection_declarer: nil, protection_declared_at: nil)
  end
end

#
# ============================================================================
# GLOSSARY: MediaAsset
# ============================================================================
#
# MediaAsset (this file)
#   Associations              belongs_to :workspace, belongs_to :source_asset, belongs_to :uploader, belongs_to
#                             :protection_declarer, has_many :variants, has_many :media_chunks, has_many
#                             :processing_requests, has_one :upload_session, has_many :targets
#   STATES
#   kind (string_enum)
#   state (string_enum)
#   media_kind (string_enum)
#   file_name                 The file's name in the library, for display.
#   missing?
#   post_media_in_use?        Whether a draft or scheduled post uses this file or one of its versions.
#   declare_protection!(by:, tool: nil)  The author's statement that this image was protected against AI
#                             training before upload (design specifications/07).
#   withdraw_protection!

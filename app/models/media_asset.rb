# frozen_string_literal: true

# A stored file, original or variant, held in PostgreSQL chunks
# (design specifications/02, PostgreSQL media storage; 07 for protection).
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

  string_enum :kind, %w[original variant]
  string_enum :state, STATES
  string_enum :media_kind, %w[image video audio], prefix: :media, validate: { allow_nil: true }

  validates :byte_size, numericality: { only_integer: true, in: 1..268_435_456 }
  validates :original_filename, length: { maximum: 255 }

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
#                             :processing_requests, has_one :upload_session
#   STATES
#   kind (string_enum)
#   state (string_enum)
#   media_kind (string_enum)
#   declare_protection!(by:, tool: nil)  The author's statement that this image was protected against AI
#                             training before upload (design specifications/07).
#   withdraw_protection!

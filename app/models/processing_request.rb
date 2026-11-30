# frozen_string_literal: true

# One FFmpeg service job for a media asset (design specifications/08,
# processing_requests; 03 for the remote contract). Validation of an
# original is a `metadata` request; every other operation produces a variant.
class ProcessingRequest < ApplicationRecord
  OPERATIONS = %w[transcode resize thumbnail extract_audio trim remux metadata].freeze
  ACTIVE_STATES = %w[pending submitting submitted downloading].freeze
  FINISHED_STATES = %w[completed failed abandoned].freeze

  belongs_to :workspace
  belongs_to :source_asset, class_name: "MediaAsset"
  belongs_to :result_asset, class_name: "MediaAsset", optional: true

  string_enum :operation, OPERATIONS, prefix: true
  string_enum :state, ACTIVE_STATES + FINISHED_STATES

  validates :output_format, length: { maximum: 16 }, presence: true
  validates :variant_key, length: { maximum: 128 }, presence: true
  validates :idempotency_key, length: { in: 16..128 }

  before_validation { self.idempotency_key ||= self.class.new_idempotency_key }

  scope :active, -> { where(state: ACTIVE_STATES) }
  scope :due, ->(now = Time.current) { active.where("next_attempt_at <= ?", now) }
  # Finished jobs whose remote copy the service may still hold (02, Validation, previews and processing).
  scope :remote_cleanup, -> { where(state: FINISHED_STATES, remote_deleted_at: nil).where.not(remote_job_id: nil) }

  def self.new_idempotency_key = "sc-#{SecureRandom.hex(16)}"

  def active? = ACTIVE_STATES.include?(state)

  def metadata? = operation_metadata?
end

#
# ============================================================================
# GLOSSARY: ProcessingRequest
# ============================================================================
#
# ProcessingRequest (this file)
#   Associations              belongs_to :workspace, belongs_to :source_asset, belongs_to :result_asset
#   OPERATIONS
#   ACTIVE_STATES
#   FINISHED_STATES
#   operation (string_enum)
#   state (string_enum)
#   active (scope)
#   due (scope)
#   remote_cleanup (scope)    Finished jobs whose remote copy the service may still hold (02, Validation,
#                             previews and processing).
#   self.new_idempotency_key
#   active?
#   metadata?

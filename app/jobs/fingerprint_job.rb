# frozen_string_literal: true

require "net/http"

class FingerprintJob < ApplicationJob
  ALGORITHM = "orb-v1"
  queue_as :media

  def perform
    PublishAttempt.where(state: "published").where.not(id: PublishedFingerprint.select(:publish_attempt_id))
                  .order(:started_at).limit(50).each { |attempt| PublishedFingerprint.record!(attempt) }
    return if ENV["SIGNALCRAFT_FINGERPRINT_URL"].blank?

    # Background batches cap CPU use and keep UI and publishing free of encoder calls.
    MediaAsset.where(state: "ready", missing_at: nil, media_kind: %w[image video])
              .where.not(sha256: nil).where.not(library_path: nil)
              .where(<<~SQL.squish).order(:ready_at).limit(4).each { |asset| index_asset(asset) }
                NOT EXISTS (SELECT 1 FROM media_fingerprints f WHERE f.workspace_id = media_assets.workspace_id
                  AND f.sha256 = encode(media_assets.sha256, 'hex'))
              SQL
  end

  private

  def index_asset(asset)
    hash = asset.sha256.unpack1("H*")
    frames = request("/fingerprint", kind: asset.media_kind, path: asset.library_path).fetch("frames")
    candidates = MediaFingerprint.where(workspace_id: asset.workspace_id, media_kind: asset.media_kind)
                                 .where("descriptor->>'algorithm' = ?", ALGORITHM)
                                 .order(created_at: :desc).limit(asset.media_video? ? 12 : 48).pluck(:sha256, :descriptor)
                                 .to_h.transform_values { |descriptor| descriptor.fetch("frames") }
    matches = frames.any? && candidates.any? ?
      request("/compare", kind: asset.media_kind, frames: frames, candidates: candidates).fetch("matches") : []
    MediaFingerprint.upsert({ workspace_id: asset.workspace_id, sha256: hash, media_kind: asset.media_kind,
                              descriptor: { algorithm: ALGORITHM, frames: frames }, similar_hashes: matches & candidates.keys },
                            unique_by: %i[workspace_id sha256])
  rescue Net::OpenTimeout, Net::ReadTimeout, SystemCallError, IOError, SocketError => error
    Rails.logger.warn("[fingerprint] #{error.class}")
  end

  def request(path, payload)
    uri = URI.join(ENV.fetch("SIGNALCRAFT_FINGERPRINT_URL"), path)
    response = Net::HTTP.start(uri.host, uri.port, nil, open_timeout: 2, read_timeout: 35) do |http|
      http.post(uri.path, JSON.generate(payload), "Content-Type" => "application/json")
    end
    return { "frames" => [], "matches" => [] } if response.code == "422"
    raise IOError, "fingerprint service unavailable" unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end
end

# GLOSSARY: FingerprintJob
#   ALGORITHM         Version of the descriptors stored with each fingerprint.
#   perform           Backfills confirmed publications and a bounded batch of visual fingerprints.
#   index_asset(asset)  Records one asset's descriptors and matches.
#   request(path, payload)  Calls the isolated local fingerprint service.

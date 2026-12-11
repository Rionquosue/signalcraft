# frozen_string_literal: true

module Publishing
  module RepostReview
    APPROVAL = "_repost_approval"
    POST_URL = %r{https?://[^\s<>"]+}i

    module_function

    def text_digest(text)
      normalized = text.to_s.unicode_normalize(:nfkc).downcase.squish
      Digest::SHA256.hexdigest(normalized) if normalized.present?
    end

    def hashes(asset)
      return [] unless asset&.media_kind.in?(%w[image video]) && asset.sha256

      [asset.sha256.unpack1("H*")]
    end

    def find_matches(target)
      sources = target.effective_media.includes(:media_asset).flat_map { |item| hashes(item.media_asset) }.uniq
      all_hashes = MediaFingerprint.expand(target.workspace_id, sources)
      digest = text_digest(target.effective_body)
      urls = target.effective_body.to_s.scan(POST_URL).first(20).map { |url| url.sub(/[),.!?;]+\z/, "") }
      scope = PublishedFingerprint.confirmed.where(workspace_id: target.workspace_id, social_account_id: target.social_account_id)
                                  .where.not(post_targets: { post_id: target.post_id })
      media = all_hashes.any? ? scope.where("media_hashes && ARRAY[?]::text[]", all_hashes) : scope.none
      text = digest ? scope.where(text_digest: digest) : scope.none
      links = urls.any? ? scope.where(publish_attempts: { remote_url: urls }) : scope.none
      media.or(text).or(links).includes(publish_attempt: { post_target: :social_account })
           .order(Arel.sql("publish_attempts.finished_at DESC NULLS LAST"), :publish_attempt_id).limit(5).to_a
    end

    def approval_key(target, matches, revision: target.revision)
      Digest::SHA256.hexdigest([target.id, revision, *matches.map(&:publish_attempt_id).sort].join(":"))
    end

    def pending?(target)
      matches = find_matches(target)
      matches.any? && target.provider_options.to_h[APPROVAL] != approval_key(target, matches)
    end
  end
end

# GLOSSARY: Publishing::RepostReview
#   APPROVAL                 Provider option key holding a destination's repost approval.
#   POST_URL                 Links in post text, matched against the URLs of earlier publications.
#   text_digest(text)        Canonical text fingerprint.
#   hashes(asset)            Exact image or video digest.
#   find_matches(target)     Most recent confirmed matches for the same workspace account.
#   approval_key(target, matches)  Approval tied to one revision and match set.
#   pending?(target)         Whether to request human review.

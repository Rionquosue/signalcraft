# frozen_string_literal: true

module Links
  # Replaces trackable URLs in a target's text with that target's own short
  # links (design specifications/09, Tracked links), when the snapshot is
  # taken. Only store product URLs and owner-approved domains are tracked;
  # anything else is published as typed, so /r/ is never an open redirect.
  # Platforms whose captions are not clickable keep the text unchanged, as
  # does a copy whose "Track clicks" is off (11-1).
  module Tracker
    URL = %r{https://[^\s<>"']+}i
    TRAILING = /[.,;:!?)\]}'"]+\z/

    module_function

    def enabled? = SignalCraft.settings.tracked_links == "on"

    def substitute(target)
      text = target.effective_body.to_s
      return text unless enabled? && in_post?(target) && target.track_links

      text.gsub(URL) do |match|
        url = match.sub(TRAILING, "")
        suffix = match.delete_prefix(url)
        link = link_for(target, url)
        link ? link.short_url + suffix : match
      end
    end

    # Whether the text has a link that would be tracked (for the composer's toggle).
    def trackable_text?(target)
      target.effective_body.to_s.scan(URL).any? do |match|
        url = match.sub(TRAILING, "")
        store_product(target.workspace_id, url) || trackable?(target.workspace_id, url)
      end
    end

    def in_post?(target)
      target.social_account.plugin.manifest.dig("capabilities", "link_placement") == "in_post"
    end

    def link_for(target, url)
      product = store_product(target.workspace_id, url)
      return nil unless product || trackable?(target.workspace_id, url)

      TrackedLink.active.find_or_create_by!(post_target_id: target.id, destination_url: url) do |link|
        link.assign_attributes(workspace_id: target.workspace_id, social_account_id: target.social_account_id,
                               store_product_id: product&.id, created_by: target.updated_by)
      end
    end

    # A connected store's product page, so clicks can be attributed to it (09).
    def store_product(workspace_id, url)
      normalized = url.sub(%r{[?#].*\z}, "").chomp("/")
      StoreProduct.joins(:store_account).where(workspace_id: workspace_id, store_accounts: { connection_status: "connected" })
                  .where("rtrim(split_part(store_products.url, '?', 1), '/') = :url", url: normalized).first
    end

    def trackable?(workspace_id, url)
      host = URI(url).host.to_s.downcase.delete_prefix("www.")
      return false if host.empty? || url.length > 2048

      ApprovedLinkDomain.where(workspace_id: workspace_id).pluck(:domain).any? { |domain| host == domain || host.end_with?(".#{domain}") }
    rescue URI::InvalidURIError
      false
    end
  end
end

#
# ============================================================================
# GLOSSARY: Links::Tracker
# ============================================================================
#
# Links::Tracker (this file)
#   URL
#   TRAILING
#   enabled?
#   substitute(target)
#   trackable_text?(target)   Whether the text has a link that would be tracked (for the composer's toggle).
#   in_post?(target)
#   link_for(target, url)
#   store_product(workspace_id, url)  A connected store's product page, so clicks can be attributed to it (09).
#   trackable?(workspace_id, url)

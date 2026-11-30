# frozen_string_literal: true

module Links
  # Replaces trackable URLs in a target's text with that target's own short
  # links (design specifications/09, Tracked links), when the snapshot is
  # taken. Only store product URLs and owner-approved domains are tracked;
  # anything else is published as typed, so /r/ is never an open redirect.
  # Platforms whose captions are not clickable keep the text unchanged.
  module Tracker
    URL = %r{https://[^\s<>"']+}i
    TRAILING = /[.,;:!?)\]}'"]+\z/

    module_function

    def enabled? = SignalCraft.settings.tracked_links == "on"

    def substitute(target)
      text = target.effective_body.to_s
      return text unless enabled? && in_post?(target)

      text.gsub(URL) do |match|
        url = match.sub(TRAILING, "")
        suffix = match.delete_prefix(url)
        link = link_for(target, url)
        link ? link.short_url + suffix : match
      end
    end

    def in_post?(target)
      target.social_account.plugin.manifest.dig("capabilities", "link_placement") == "in_post"
    end

    def link_for(target, url)
      return nil unless trackable?(target.workspace_id, url)

      TrackedLink.active.find_or_create_by!(post_target_id: target.id, destination_url: url) do |link|
        link.assign_attributes(workspace_id: target.workspace_id, social_account_id: target.social_account_id,
                               created_by: target.updated_by)
      end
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

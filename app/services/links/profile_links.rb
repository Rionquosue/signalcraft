# frozen_string_literal: true

module Links
  # Per-account profile links for platforms whose captions aren't clickable
  # (design specifications/09, Profile links; 11-1): one tracked link per
  # account and destination, shown on the Accounts page and in the
  # composer. Clicks are credited to the account, not to a post.
  module ProfileLinks
    # The destination isn't a store product or an approved site.
    class Invalid < StandardError; end

    module_function

    def profile_only?(account)
      account.plugin.manifest.dig("capabilities", "link_placement") == "profile_only"
    end

    def for_account(account)
      TrackedLink.active.where(social_account: account, post_target_id: nil).order(:created_at)
    end

    # Creates (or returns) the account's profile link to `url`.
    def create!(account, url, by:)
      url = url.to_s.strip
      raise Invalid, "Enter an https:// address." unless url.start_with?("https://")

      product = Tracker.store_product(account.workspace_id, url)
      unless product || Tracker.trackable?(account.workspace_id, url)
        raise Invalid, "Add this site in Settings → Tracked links first, or choose a store product."
      end

      TrackedLink.active.find_or_create_by!(social_account: account, post_target_id: nil, destination_url: url) do |link|
        link.assign_attributes(workspace_id: account.workspace_id, store_product_id: product&.id, creator: by)
      end
    end

    # Stops the link redirecting; clicks already counted are kept.
    def disable!(link)
      link.update!(disabled_at: Time.current)
    end

    # The account's profile link for a destination in `text`, if any.
    def for_text(account, text)
      urls = text.to_s.scan(Tracker::URL).map { |match| match.sub(Tracker::TRAILING, "") }
      links = for_account(account).to_a
      links.find { |link| urls.include?(link.destination_url) } || links.first
    end
  end
end

#
# ============================================================================
# GLOSSARY: Links::ProfileLinks
# ============================================================================
#
# Links::ProfileLinks (this file)
#   profile_only?(account)
#   for_account(account)
#   create!(account, url, by:)  Creates (or returns) the account's profile link to `url`.
#   disable!(link)            Stops the link redirecting; clicks already counted are kept.
#   for_text(account, text)   The account's profile link for a destination in `text`, if any.

# frozen_string_literal: true

module SignalcraftDiscordYagpdb
  # Discord channels through the YAGPDB socialpub relay (design
  # specifications/02-9): the shared relay protocol plus Discord's options.
  class Addon < SignalCraft::RelayAddon
    def delivery_options(settings)
      options = {}
      roles = settings["mention_role_ids"].to_s.split(/[\s,]+/).grep(/\A\d{5,25}\z/)
      options["mention_role_ids"] = roles if roles.any?
      options["publish_announcement"] = true if settings["publish_announcement"]
      options["suppress_link_previews"] = true if settings["suppress_link_previews"]
      options
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftDiscordYagpdb::Addon
# ============================================================================
#
# SignalcraftDiscordYagpdb::Addon (this file)
#   delivery_options(settings)

# frozen_string_literal: true

module SignalcraftTelegramBot
  # Telegram chats through your own bot (design specifications/02-10): the
  # shared relay protocol plus Telegram's options.
  class Addon < SignalCraft::RelayAddon
    # A bot on long polling elsewhere can collect deliveries instead (10, Modes).
    def pull_mode? = true

    def delivery_options(settings)
      { "silent" => settings["silent"] ? true : nil,
        "suppress_link_previews" => settings["suppress_link_previews"] ? true : nil }.compact
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftTelegramBot::Addon
# ============================================================================
#
# SignalcraftTelegramBot::Addon (this file)
#   pull_mode?                A bot on long polling elsewhere can collect deliveries instead (10, Modes).
#   delivery_options(settings)

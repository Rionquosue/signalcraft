# frozen_string_literal: true

module SignalcraftTelegramBot
  # Telegram chats through your own bot (design specifications/02-10): the
  # shared relay protocol plus Telegram's options.
  class Addon < SignalCraft::RelayAddon
    def delivery_options(settings)
      { "silent" => settings["silent"] ? true : nil,
        "suppress_link_previews" => settings["suppress_link_previews"] ? true : nil }.compact
    end
  end
end

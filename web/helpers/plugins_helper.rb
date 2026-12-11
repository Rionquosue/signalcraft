# frozen_string_literal: true

# Addon status language for Settings → Plugins (design specifications/04,
# Manifest and discovery: the owner dashboard exposes load failures).
module PluginsHelper
  def plugin_problem(plugin)
    case plugin.load_status
    when "missing" then "it is no longer installed on this server. Its accounts' publications are blocked."
    else plugin.load_error.presence || "its manifest could not be loaded."
    end
  end

  # An exact span for rate limits and poll ages: 900 -> "15 minutes",
  # 86_400 -> "1 day", 5_400 -> "90 minutes". `per: true` drops a count of
  # one ("per day").
  def plugin_duration(seconds, per: false)
    [[86_400, "day"], [3600, "hour"], [60, "minute"], [1, "second"]].each do |size, unit|
      next unless (seconds % size).zero?

      return per && seconds == size ? unit : pluralize(seconds / size, unit)
    end
  end
end

#
# ============================================================================
# GLOSSARY: PluginsHelper
# ============================================================================
#
# PluginsHelper (this file)
#   plugin_problem(plugin)
#   plugin_duration(seconds, per:)  An exact span ("15 minutes", "1 day") for rate limits and poll ages.

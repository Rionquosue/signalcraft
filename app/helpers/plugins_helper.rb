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
end

#
# ============================================================================
# GLOSSARY: PluginsHelper
# ============================================================================
#
# PluginsHelper (this file)
#   plugin_problem(plugin)

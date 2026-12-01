# frozen_string_literal: true

module Publishing
  # Per-post platform options an addon declares in its manifest's
  # `target_options` (design specifications/11-2): validated before they are
  # stored on a target, and merged over the workspace's addon settings when
  # the post is sent, so addons read them through `context.settings`.
  module TargetOptions
    # A submitted value the declaration doesn't allow.
    class Invalid < StandardError; end

    module_function

    def declared(plugin) = Array(plugin&.manifest&.dig("target_options"))

    # The submitted options cleaned against the declaration: unknown keys
    # refused, blanks dropped (blank means "use the workspace setting").
    def clean(plugin, submitted)
      options = declared(plugin).to_h { |option| [option["key"], option] }
      submitted = submitted.to_h.transform_keys(&:to_s)
      unknown = submitted.keys - options.keys
      raise Invalid, "Unknown option: #{unknown.join(', ')}." if unknown.any?

      submitted.each_with_object({}) do |(key, value), clean|
        option = options.fetch(key)
        value = value.to_s.strip
        next if value.empty?

        clean[key] = cast(option, value)
      end
    end

    # Workspace settings with the target's own options on top.
    def merge(settings, plugin, provider_options)
      keys = declared(plugin).map { |option| option["key"] }
      settings.merge(provider_options.to_h.slice(*keys).compact_blank)
    end

    def cast(option, value)
      case option["type"]
      when "enum"
        raise Invalid, "#{option['label'] || option['key']} must be one of #{option['values'].join(', ')}." unless option["values"].include?(value)

        value
      when "boolean"
        raise Invalid, "#{option['label'] || option['key']} must be yes or no." unless %w[true false 1 0].include?(value)

        %w[true 1].include?(value)
      else
        max = option["max_length"]
        raise Invalid, "#{option['label'] || option['key']} can be at most #{max} characters." if max && value.length > max

        value
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::TargetOptions
# ============================================================================
#
# Publishing::TargetOptions (this file)
#   declared(plugin)
#   clean(plugin, submitted)  The submitted options cleaned against the declaration: unknown keys refused,
#                             blanks dropped (blank means "use the workspace setting").
#   merge(settings, plugin, provider_options)  Workspace settings with the target's own options on top.
#   cast(option, value)

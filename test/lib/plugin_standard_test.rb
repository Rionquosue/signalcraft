# frozen_string_literal: true

require_relative "lib_test_helper"
require "yaml"
require "signal_craft/plugins/manifest"
require "signal_craft/plugins/config"

# The manifest rules of docs/for_agents/plugin_standard.md, checked against
# every addon in plugins/.
class PluginStandardTest < Minitest::Test
  Manifest = SignalCraft::Plugins::Manifest
  PLUGINS = File.expand_path("../../plugins", __dir__)
  DEFAULT_REQUIRED = %w[boolean integer decimal].freeze

  def manifests
    Dir[File.join(PLUGINS, "*", "signalcraft_plugin.yml")].sort.to_h do |path|
      [File.basename(File.dirname(path)), YAML.safe_load_file(path)]
    end
  end

  def test_every_manifest_is_valid_and_named_after_its_directory
    manifests.each do |dir, data|
      manifest = Manifest.build(data)
      assert_equal dir, manifest.id
    end
  end

  def test_manifest_keys_follow_the_standard_order
    manifests.each do |id, data|
      order = Manifest::TOP_LEVEL_KEYS & data.keys
      assert_equal order, data.keys, "#{id}: keys out of order"
    end
  end

  # Endpoints live in config.defaults.yml (docs/plugins/configuration.md);
  # the shipped defaults must validate against the manifest's hosts.
  def test_addons_that_call_providers_ship_valid_config_defaults_with_an_api_endpoint
    config = SignalCraft::Plugins::Config
    manifests.each do |id, data|
      defaults = config.read_yaml(config.defaults_path(id, plugins_dir: Pathname(PLUGINS)))
      if data.dig("auth", "strategy") == "relay_token"
        assert_nil defaults, "#{id}: a relay addon makes no requests and ships no config"
        next
      end

      assert defaults, "#{id}: ships no #{config::DEFAULTS_FILE}"
      assert defaults.dig("endpoints", "api"), "#{id}: names no 'api' endpoint"
      assert_empty config.validate(defaults, defaults: defaults, hosts: Array(data["hosts"])), id
      assert(Hash(defaults["credentials"]).values.none? { |v| v.is_a?(String) && !v.empty? }, "#{id}: secrets in defaults")
      assert_not_empty Array(defaults["rate_limits"]), "#{id}: declares no rate limits"
    end
  end

  def test_settings_are_labelled_and_have_defaults_where_required
    manifests.each do |id, data|
      Array(data["settings"]).each do |field|
        where = "#{id}.#{field['key']}"
        refute_empty field["label"].to_s, "#{where}: no label"
        refute field["label"].to_s.end_with?(":"), "#{where}: label ends with a colon"
        needs_default = DEFAULT_REQUIRED.include?(field["type"]) || (field["type"] == "enum" && field["values"])
        assert field.key?("default"), "#{where}: no default" if needs_default
      end
    end
  end

  def test_unit_suffixes_match_their_types
    manifests.each do |id, data|
      Array(data["settings"]).each do |field|
        key = field["key"]
        assert_equal "decimal", field["type"], "#{id}.#{key}: _percent is a decimal" if key.end_with?("_percent")
        assert_equal "integer", field["type"], "#{id}.#{key}: _minor is an integer" if key.end_with?("_minor")
      end
    end
  end

  def test_target_options_override_a_matching_setting
    manifests.each do |id, data|
      settings = Array(data["settings"]).to_h { |field| [field["key"], field] }
      Array(data["target_options"]).each do |option|
        where = "#{id}.#{option['key']}"
        setting = settings[option["key"]]
        assert setting, "#{where}: no workspace setting with this key"
        assert_equal setting.values_at("type", "label"), option.values_at("type", "label"), "#{where}: type or label differs"
        refute option.key?("default"), "#{where}: options take the workspace setting as their default"
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: PluginStandardTest
# ============================================================================
#
# PluginStandardTest (this file)
#   Manifest
#   PLUGINS
#   DEFAULT_REQUIRED
#   manifests                 Each addon directory's manifest data.
#   test_every_manifest_is_valid_and_named_after_its_directory
#   test_manifest_keys_follow_the_standard_order
#   test_addons_that_call_providers_ship_valid_config_defaults_with_an_api_endpoint
#   test_settings_are_labelled_and_have_defaults_where_required
#   test_unit_suffixes_match_their_types
#   test_target_options_override_a_matching_setting

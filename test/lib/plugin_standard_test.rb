# frozen_string_literal: true

require_relative "lib_test_helper"
require "yaml"
require "signal_craft/plugins/manifest"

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

  def test_addons_that_call_providers_declare_an_api_endpoint
    manifests.each do |id, data|
      next if data.dig("auth", "strategy") == "relay_token"

      assert data.dig("endpoints", "api"), "#{id}: declares no 'api' endpoint"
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
#   test_addons_that_call_providers_declare_an_api_endpoint
#   test_settings_are_labelled_and_have_defaults_where_required
#   test_unit_suffixes_match_their_types
#   test_target_options_override_a_matching_setting

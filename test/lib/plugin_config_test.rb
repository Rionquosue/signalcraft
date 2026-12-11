# frozen_string_literal: true

require_relative "lib_test_helper"
require "json"
require "signal_craft/plugins/config"

# Per-addon config files (docs/plugins/configuration.md): generated from the
# addon's defaults, the deployment's values kept, credentials encrypted with
# a salt per value, everything checked against the manifest's hosts.
class PluginConfigTest < Minitest::Test
  include LibTestHelper
  Config = SignalCraft::Plugins::Config
  SecretBox = SignalCraft::Plugins::SecretBox
  KEY = "k" * 32
  Settings = Struct.new(:encryption_primary_keys, :outbound_private_hosts, :provider_endpoints,
                        :provider_app_credentials, :provider_budgets, keyword_init: true)

  DEFAULTS = <<~YAML
    schema_version: 1
    endpoints:
      api: https://api.example.com/v1
      home: instance
    credentials:
      client_id: null
      client_secret: null
      audited: false
    rate_limits:
      - { name: posts, limit: 10, per_seconds: 60, scope: account, method: POST, path: "/v1/posts" }
    metrics_poll_after: [3600, 86400]
    monthly_budget_usd: null
  YAML

  def setup
    @dir = Pathname(Dir.mktmpdir("signalcraft-plugin-config"))
    write(@dir.join("plugins/demo/signalcraft_plugin.yml"), "id: demo\nhosts: [api.example.com, \"*.cdn.example.com\"]\n")
    write(@dir.join("plugins/demo/config.defaults.yml"), DEFAULTS)
    @root_before = SignalCraft.instance_variable_get(:@root)
    @settings_before = SignalCraft.instance_variable_get(:@settings)
    SignalCraft.instance_variable_set(:@root, @dir)
    use_settings
    @directory_before = Config.instance_variable_get(:@directory)
    Config.directory = nil
    Config.clear_cache!
  end

  def teardown
    SignalCraft.instance_variable_set(:@root, @root_before)
    SignalCraft.instance_variable_set(:@settings, @settings_before)
    Config.directory = @directory_before
    Config.clear_cache!
    FileUtils.rm_rf(@dir)
  end

  def use_settings(keys: [KEY], private_hosts: [], endpoints: {}, apps: nil, budgets: {})
    SignalCraft.instance_variable_set(:@settings, Settings.new(encryption_primary_keys: keys, outbound_private_hosts: private_hosts,
                                                               provider_endpoints: endpoints, provider_app_credentials: apps,
                                                               provider_budgets: budgets))
  end

  def generate!(**options) = Config.generate!("demo", hosts: Config.manifest_hosts("demo"), **options)
  def file = Config.path("demo")
  def data = YAML.safe_load(file.read)

  def test_generates_the_deployment_file_from_the_defaults_without_secrets
    assert_equal :created, generate!
    assert_equal @dir.join("config/plugins/demo.yml"), file
    assert_equal 0o600, file.stat.mode & 0o777
    assert_equal "https://api.example.com/v1", data.dig("endpoints", "api")
    assert_equal({ "client_id" => nil, "client_secret" => nil, "audited" => false }, data["credentials"])
    assert_equal :unchanged, generate!, "running again changes nothing"
  end

  def test_the_first_file_takes_the_older_provider_settings_and_encrypts_credentials
    use_settings(endpoints: { "demo" => { "api" => "https://eu.cdn.example.com/v1" } },
                 apps: JSON.generate("demo" => { "client_key" => "older-name", "client_secret" => "s3cret", "audited" => true }),
                 budgets: { "demo" => 25_500_000 })
    generate!(legacy: SignalCraft.settings)

    refute_includes file.read, "s3cret"
    refute_includes file.read, "older-name"
    assert SecretBox.encrypted?(data.dig("credentials", "client_secret"))
    config = Config.for("demo")
    assert_equal({ "client_id" => "older-name", "client_secret" => "s3cret", "audited" => true }, config.credentials,
                 "an older TikTok-style client_key becomes client_id")
    assert_equal "https://eu.cdn.example.com/v1", config.endpoint(:api)
    assert_equal 25_500_000, config.monthly_budget_micros
  end

  def test_keeps_the_operators_values_adds_new_keys_and_drops_removed_ones
    generate!
    edited = data.merge("monthly_budget_usd" => 10, "metrics_poll_after" => [7200])
    edited["credentials"]["client_id"] = "typed-in-plaintext"
    edited["endpoints"]["gone"] = "https://api.example.com"
    file.write(YAML.dump(edited))
    write(@dir.join("plugins/demo/config.defaults.yml"), DEFAULTS.sub("  home: instance\n", "  home: instance\n  media: https://api.example.com/media\n"))

    assert_equal :updated, generate!
    assert_equal 10, data["monthly_budget_usd"]
    assert_equal [7200], data["metrics_poll_after"]
    assert_equal "https://api.example.com/media", data.dig("endpoints", "media")
    refute data["endpoints"].key?("gone")
    refute_includes file.read, "typed-in-plaintext", "plaintext typed into the file is encrypted"
    assert_equal "typed-in-plaintext", Config.for("demo").credentials["client_id"]
  end

  def test_endpoints_must_be_https_on_the_manifest_hosts_or_an_allowlisted_private_host
    generate!
    bad = data
    bad["endpoints"] = { "api" => "https://evil.example.org", "home" => "https://api.example.com" }
    bad["rate_limits"] = [{ "name" => "x", "limit" => 0, "per_seconds" => 60, "scope" => "everyone", "colour" => 1 }]
    file.write(YAML.dump(bad))
    error = assert_raises(Config::Invalid) { Config.for("demo") }
    assert(error.errors.any? { |e| e.include?("evil.example.org is not in the manifest's hosts") }, error.errors.inspect)
    assert_includes error.errors, "endpoints.home: must be 'instance'"
    assert_includes error.errors, "rate_limits.x: limit must be a whole number above 0"
    assert_includes error.errors, "rate_limits.x: unknown key 'colour'"
    assert(error.errors.any? { |e| e.start_with?("rate_limits.x: scope must be one of") })

    bad["endpoints"] = { "api" => "http://proxy.lan:8080/demo", "home" => "instance" }
    bad["rate_limits"] = []
    file.write(YAML.dump(bad))
    assert_raises(Config::Invalid) { Config.load("demo", file) }
    use_settings(private_hosts: ["proxy.lan"])
    assert_equal "http://proxy.lan:8080/demo", Config.load("demo", file).endpoint(:api), "an operator-allowlisted proxy"
  end

  def test_a_copied_file_is_unreadable_and_values_cannot_be_moved_between_keys
    generate!
    Config.set_credential!("demo", "client_id", "the-id")
    Config.set_credential!("demo", "client_secret", "the-secret")
    copied = file.read

    use_settings(keys: ["another-deployment-key-of-32-chars!"])
    Config.clear_cache!
    assert_raises(SecretBox::Error) { Config.for("demo").credentials }

    use_settings
    file.write(copied.sub(/client_id: (\S+)/) { "client_id: #{data.dig('credentials', 'client_secret')}" })
    Config.clear_cache!
    assert_raises(SecretBox::Error) { Config.for("demo").credentials }
  end

  def test_each_value_gets_its_own_salt
    one = SecretBox.encrypt("same", name: "demo/a", keys: [KEY])
    two = SecretBox.encrypt("same", name: "demo/a", keys: [KEY])
    refute_equal one, two
    refute_equal one.split(":")[2], two.split(":")[2], "different salts"
    assert_equal "same", SecretBox.decrypt(one, name: "demo/a", keys: [KEY])
  end

  def test_appending_a_key_and_regenerating_reencrypts_under_the_newest_key
    generate!
    Config.set_credential!("demo", "client_secret", "rotate-me")
    use_settings(keys: [KEY, "n" * 32])
    generate!
    use_settings(keys: ["n" * 32])
    Config.clear_cache!
    assert_equal "rotate-me", Config.for("demo").credentials["client_secret"]
  end

  def test_set_credential_knows_only_the_addons_credentials
    generate!
    error = assert_raises(Config::Invalid) { Config.set_credential!("demo", "api_token", "x") }
    assert_includes error.message, "'api_token' is not one of its credentials"
    Config.set_credential!("demo", "audited", "yes")
    assert_equal true, data.dig("credentials", "audited")
    assert_equal({ "client_id" => false, "client_secret" => false, "audited" => true }, Config.for("demo").credential_status)
  end

  def test_defaults_with_secret_values_are_refused
    write(@dir.join("plugins/demo/config.defaults.yml"), DEFAULTS.sub("client_secret: null", "client_secret: shipped"))
    error = assert_raises(Config::Invalid) { generate! }
    assert_includes error.message, "the defaults must not contain credential values"
  end

  def test_an_addon_without_defaults_has_no_config
    assert_nil Config.for("relay_only")
    assert_nil Config.generate!("relay_only", hosts: [])
  end
end

#
# ============================================================================
# GLOSSARY: PluginConfigTest
# ============================================================================
#
# PluginConfigTest (this file)
#   Config, SecretBox, KEY, Settings, DEFAULTS
#   setup, teardown           A throwaway root with one "demo" addon.
#   use_settings(keys:, private_hosts:, endpoints:, apps:, budgets:)
#   generate!(**options), file, data
#   test_generates_the_deployment_file_from_the_defaults_without_secrets
#   test_the_first_file_takes_the_older_provider_settings_and_encrypts_credentials
#   test_keeps_the_operators_values_adds_new_keys_and_drops_removed_ones
#   test_endpoints_must_be_https_on_the_manifest_hosts_or_an_allowlisted_private_host
#   test_a_copied_file_is_unreadable_and_values_cannot_be_moved_between_keys
#   test_each_value_gets_its_own_salt
#   test_appending_a_key_and_regenerating_reencrypts_under_the_newest_key
#   test_set_credential_knows_only_the_addons_credentials
#   test_defaults_with_secret_values_are_refused
#   test_an_addon_without_defaults_has_no_config

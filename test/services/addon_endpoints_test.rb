# frozen_string_literal: true

require "test_helper"

class AddonEndpointsTest < ActiveSupport::TestCase
  setup do
    install_addon!("x")
    install_addon!("mastodon")
  end

  test "an endpoint is the config's base URL, the deployment's where it changed it" do
    assert_equal "https://api.x.com", AddonEndpoints.resolve("x", :api), "the shipped default"

    with_plugin_config("x", endpoints: { "api" => "https://proxy.example.org/x/" }) do
      assert_equal "https://proxy.example.org/x", AddonEndpoints.resolve("x", :api)
      assert_equal "https://x.com", AddonEndpoints.resolve("x", :authorize), "other endpoints keep their default"
    end
  end

  test "an instance endpoint is the connection's server" do
    assert_equal "https://mastodon.social", AddonEndpoints.resolve("mastodon", :api, instance_host: "mastodon.social")
    assert_equal "http://social.lan", AddonEndpoints.resolve("mastodon", :api, instance_host: "http://social.lan/")
    assert_raises(AddonEndpoints::Unknown) { AddonEndpoints.resolve("mastodon", :api) }
  end

  test "an endpoint the config does not name is refused" do
    assert_raises(AddonEndpoints::Unknown) { AddonEndpoints.resolve("x", :upload) }
    assert_raises(AddonEndpoints::Unknown) { AddonEndpoints.resolve("not_installed", :api) }
  end
end

#
# ============================================================================
# GLOSSARY: AddonEndpointsTest
# ============================================================================
#
# AddonEndpointsTest (this file)
#   test "an endpoint is the config's base URL, the deployment's where it changed it"
#   test "an instance endpoint is the connection's server"
#   test "an endpoint the config does not name is refused"

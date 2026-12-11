# frozen_string_literal: true

require "test_helper"

# Accounts::Connection.default_registration for OAuth addons that use the
# operator's provider app (design specifications/08, plugin_app_registrations).
class Accounts::ConnectionTest < ActiveSupport::TestCase
  setup do
    @plugin = install_addon!("x")
    PluginAppRegistration.where(plugin_id: "x").delete_all
  end

  test "creates an operator_config registration when the deployment has the provider app" do
    with_plugin_config("x", credentials: { "client_id" => "id", "client_secret" => "secret" }) do
      registration = Accounts::Connection.default_registration(@plugin)
      assert_equal "operator_config", registration.credentials_source
      assert_equal "api.x.com", registration.instance_host
      assert_match %r{/integrations/x/callback\z}, registration.redirect_uri
    end
  end

  test "is not set up without the provider app" do
    with_plugin_config("x", credentials: { "client_id" => nil, "client_secret" => nil }) do
      assert_nil Accounts::Connection.default_registration(@plugin)
    end
    assert_not PluginAppRegistration.exists?(plugin_id: "x")
  end
end

#
# ============================================================================
# GLOSSARY: Accounts::ConnectionTest
# ============================================================================
#
# Accounts::ConnectionTest (this file)
#   test "creates an operator_config registration when the deployment has the provider app"
#   test "is not set up without the provider app"

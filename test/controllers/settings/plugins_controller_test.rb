# frozen_string_literal: true

require "test_helper"

# Settings → Plugins (design specifications/05, Plugin-driven UI; 04 lifecycle).
class Settings::PluginsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @plugin = plugins(:bluesky)
    @plugin.update!(manifest: @plugin.manifest.merge("settings" => [
      { "key" => "visibility", "type" => "enum", "values" => %w[public unlisted], "default" => "public" },
      { "key" => "max_retries", "type" => "integer", "label" => "Retries" },
      { "key" => "labels", "type" => "boolean" },
      { "key" => "api_token", "type" => "secret" }
    ]))
    sign_in_as users(:alice)
  end

  def enablement = WorkspacePlugin.find_by(workspace: workspaces(:studio), plugin: @plugin)

  test "owners see each addon with its impact and can disable and enable it" do
    WorkspacePlugin.for(workspaces(:studio), @plugin).update!(enabled: true)
    get settings_plugins_path
    assert_response :success
    assert_select "#plugin_bluesky", text: /1 account/
    assert_select "#plugin_bluesky .badge", "Enabled"

    post disable_settings_plugin_path("bluesky"), params: { workspace_id: workspaces(:studio).id }
    refute enablement.enabled?
    assert_equal "plugin.disabled", AuditEvent.last.action
    post enable_settings_plugin_path("bluesky"), params: { workspace_id: workspaces(:studio).id }
    assert enablement.reload.enabled?
    assert_equal users(:alice), enablement.enabler
  end

  test "addons that failed to load are shown with the problem and cannot be enabled" do
    @plugin.update!(load_status: "failed", load_error: "plugin_api >= 3.0 is not supported")
    get settings_plugins_path
    assert_select "#plugin_bluesky .error-text", /plugin_api >= 3.0/
    post enable_settings_plugin_path("bluesky"), params: { workspace_id: workspaces(:studio).id }
    refute enablement&.enabled?
  end

  test "declarative settings are validated, and secrets are encrypted and never shown" do
    get edit_settings_plugin_path("bluesky")
    assert_select "select[name=?]", "settings[visibility]"
    assert_select "input[type=password][name=?]", "settings[api_token]"

    patch settings_plugin_path("bluesky"), params: { workspace_id: workspaces(:studio).id,
                                                     settings: { max_retries: "two", visibility: "secret" } }
    assert_response :unprocessable_content
    assert_select ".banner, .flash, [role=alert]", /Retries must be a whole number/

    patch settings_plugin_path("bluesky"), params: { workspace_id: workspaces(:studio).id,
                                                     settings: { visibility: "unlisted", max_retries: "3", labels: "1", api_token: "s3cret" } }
    stored = enablement.settings
    assert_equal ["unlisted", 3, true], stored.values_at("visibility", "max_retries", "labels")
    refute_includes stored.to_json, "s3cret"
    assert_equal({ "visibility" => "unlisted", "max_retries" => 3, "labels" => true, "api_token" => "s3cret" },
                 enablement.resolved_settings)

    patch settings_plugin_path("bluesky"), params: { workspace_id: workspaces(:studio).id, settings: { api_token: "" } }
    assert_equal "s3cret", enablement.reload.resolved_settings["api_token"], "blank keeps the stored secret"
    get edit_settings_plugin_path("bluesky")
    refute_includes response.body, "s3cret"
  end

  test "only owners can manage plugins" do
    sign_in_as users(:bob)
    get settings_plugins_path
    assert_redirected_to root_path
    post disable_settings_plugin_path("bluesky"), params: { workspace_id: workspaces(:studio).id }
    assert_redirected_to root_path
  end
end

#
# ============================================================================
# GLOSSARY: Settings::PluginsControllerTest
# ============================================================================
#
# Settings::PluginsControllerTest (this file)
#   enablement
#   test "owners see each addon with its impact and can disable and enable it"
#   test "addons that failed to load are shown with the problem and cannot be enabled"
#   test "declarative settings are validated, and secrets are encrypted and never shown"
#   test "only owners can manage plugins"

# frozen_string_literal: true

require "test_helper"

# Connecting accounts through an addon (design specifications/04, OAuth,
# webhooks and lifecycle; 02, Credential storage).
class AccountsControllerTest < ActionDispatch::IntegrationTest
  SP = SignalCraft::SocialPublisher

  setup do
    use_fake_addon!("FakeAuthAddon")
    FakeAuthAddon.reset_auth!
    sign_in_as users(:bob)
    @plugin = plugins(:bluesky)
  end

  def strategy!(name)
    @plugin.update!(manifest: @plugin.manifest.merge("auth" => { "strategy" => name }))
  end

  def connect(**extra)
    post integration_connect_path("bluesky"), params: { workspace_id: workspaces(:studio).id, **extra }
  end

  def state_from_redirect = URI.decode_www_form(URI(response.location).query).to_h.fetch("state")

  test "OAuth with PKCE connects a new account; the state is single-use and session-bound" do
    strategy!("oauth2_pkce")
    connect
    assert_match %r{\Ahttps://bsky\.social/oauth/authorize}, response.location
    state = state_from_redirect
    challenge = FakeSocialAddon.calls.last[1][:pkce_challenge]
    stored = OauthState.sole
    assert_equal OauthState.digest(state), stored.state_digest
    refute_includes stored.attributes_before_type_cast["pkce_verifier"].to_s, stored.pkce_verifier

    get integration_callback_path("bluesky"), params: { state: state, code: "token-1" }
    account = SocialAccount.find_by!(provider_account_id: "did:plc:new")
    assert_redirected_to accounts_path(workspace_id: account.workspace_id)
    assert_equal ["connected", { "token" => "token-1" }, %w[write]],
                 [account.connection_status, JSON.parse(account.credentials), account.granted_scopes]
    verifier = FakeAuthAddon.exchanged.sole[:verifier]
    assert_equal challenge, Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
    assert_equal "account.connected", AuditEvent.last.action

    get integration_callback_path("bluesky"), params: { state: state, code: "token-2" }
    assert_equal "This sign-in link has expired. Start again.", flash[:alert]
  end

  test "a state from another session or after 10 minutes is refused" do
    strategy!("oauth2")
    connect
    state = state_from_redirect
    travel 11.minutes do
      get integration_callback_path("bluesky"), params: { state: state, code: "late" }
      assert_match(/expired/, flash[:alert])
    end

    connect
    state = state_from_redirect
    sign_in_as users(:alice)
    get integration_callback_path("bluesky"), params: { state: state, code: "stolen" }
    assert_match(/expired/, flash[:alert])
    assert_empty FakeAuthAddon.exchanged
  end

  test "reconnecting must sign in as the same provider account" do
    strategy!("oauth2")
    account = social_accounts(:studio_bluesky)
    account.update!(connection_status: "reauthorization_required")
    connect(registration_id: account.plugin_app_registration_id, reauthorize: account.id)
    get integration_callback_path("bluesky"), params: { state: state_from_redirect, code: "x" }
    assert_match(/different account/, flash[:alert])
    assert account.reload.reauthorization_required?

    FakeAuthAddon.identity = SP::AccountIdentity.new(provider_account_id: account.provider_account_id, display_name: "Back")
    connect(registration_id: account.plugin_app_registration_id, reauthorize: account.id)
    get integration_callback_path("bluesky"), params: { state: state_from_redirect, code: "fresh" }
    account.reload
    assert account.connected?
    assert_equal({ "token" => "fresh" }, JSON.parse(account.credentials))
  end

  test "app-password addons use a credential form" do
    strategy!("app_password")
    connect
    assert_redirected_to %r{/integrations/bluesky/credentials/new}
    follow_redirect!
    assert_select "input[type=password][name=?]", "credentials[app_password]"

    post integration_credentials_path("bluesky"), params: {
      workspace_id: workspaces(:studio).id, registration_id: plugin_app_registrations(:bsky).id,
      credentials: { identifier: "me.test", app_password: "abcd-efgh", unexpected: "dropped" }
    }
    assert_equal({ "identifier" => "me.test", "app_password" => "abcd-efgh" }, FakeAuthAddon.exchanged.sole[:payload])
    assert SocialAccount.find_by(provider_account_id: "did:plc:new").connected?
  end

  test "disconnecting deletes the stored sign-in and asks the provider to revoke it" do
    account = social_accounts(:studio_bluesky)
    account.update!(credentials: '{"token":"t"}')
    post disconnect_account_path(account)
    account.reload
    assert_equal ["disconnected", nil], [account.connection_status, account.credentials]
    assert_includes FakeSocialAddon.calls, [:revoke, { token: "t" }]
  end

  test "the Accounts page lists accounts and enabled providers; viewers cannot connect" do
    get accounts_path
    assert_select ".account-row", minimum: 2
    assert_select "input[type=submit][value=Connect]"

    memberships(:bob_studio).update!(role: "viewer")
    connect
    assert_redirected_to root_path
  end

  test "providers that are not enabled in the workspace cannot be connected" do
    WorkspacePlugin.where(plugin_id: "bluesky").update_all(enabled: false)
    connect
    assert_match(/not enabled/, flash[:alert])
  end
  test "app-password addons get a registration for the default or named server" do
    strategy!("app_password")
    @plugin.update!(manifest: @plugin.manifest.merge("hosts" => ["bsky.social"]))
    PluginAppRegistration.where(plugin_id: "bluesky").update_all(instance_host: "old.example")
    PluginAppRegistration.create!(plugin_id: "bluesky", instance_host: "second.example", credentials_source: "operator_config",
                                  redirect_uri: "https://localhost/integrations/bluesky/callback")

    connect
    assert_equal "bsky.social", PluginAppRegistration.find(URI.decode_www_form(URI(response.location).query).to_h["registration_id"]).instance_host
    connect(instance_host: "pds.example.org")
    assert PluginAppRegistration.exists?(plugin_id: "bluesky", instance_host: "pds.example.org")
    connect(instance_host: "bad host/")
    assert_match(/isn't set up/, flash[:alert])
  end
end

#
# ============================================================================
# GLOSSARY: AccountsControllerTest
# ============================================================================
#
# AccountsControllerTest (this file)
#   SP
#   strategy!(name)
#   connect(**extra)
#   state_from_redirect
#   test "OAuth with PKCE connects a new account; the state is single-use and session-bound"
#   test "a state from another session or after 10 minutes is refused"
#   test "reconnecting must sign in as the same provider account"
#   test "app-password addons use a credential form"
#   test "disconnecting deletes the stored sign-in and asks the provider to revoke it"
#   test "the Accounts page lists accounts and enabled providers; viewers cannot connect"
#   test "providers that are not enabled in the workspace cannot be connected"
#   test "app-password addons get a registration for the default or named server"

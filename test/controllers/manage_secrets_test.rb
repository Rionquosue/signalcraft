# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261211000002_add_manage_secrets_permission")

# The manage_secrets account permission: connecting, reconnecting, and
# entering an account's tokens, API keys and app passwords.
class ManageSecretsTest < ActionDispatch::IntegrationTest
  DENIED = "Your role in this workspace can't make that change."

  setup do
    use_fake_addon!("FakeAuthAddon")
    FakeAuthAddon.reset_auth!
    @workspace = workspaces(:studio)
    @account = social_accounts(:studio_bluesky)
    @other = @account.dup
    @other.update!(provider_account_id: "did:plc:other", display_name: "Other account")
    [@account, @other].each { |account| account.update!(connection_status: "reauthorization_required") }
    @member = memberships(:bob_studio)
    @plugin = plugins(:bluesky)
    @plugin.update!(manifest: @plugin.manifest.merge("auth" => { "strategy" => "oauth2" }))
  end

  test "a grant for one account shows Reconnect for that account only, and no Connect" do
    assign(rule("manage_secrets", @account.id))
    sign_in_as users(:bob)

    get accounts_path(workspace_id: @workspace.id)
    assert_response :success
    assert_select "input[type=hidden][name=reauthorize][value=?]", @account.id.to_s
    assert_select "input[type=hidden][name=reauthorize][value=?]", @other.id.to_s, count: 0
    assert_select "input[type=submit][value=Connect]", count: 0

    connect(reauthorize: @account.id)
    assert_match %r{\Ahttps://bsky\.social/oauth/authorize}, response.location
    connect(reauthorize: @other.id)
    assert_equal DENIED, flash[:alert]
    connect
    assert_equal DENIED, flash[:alert]
  end

  test "connecting a new account needs manage_secrets for all accounts" do
    assign
    sign_in_as users(:bob)
    get accounts_path(workspace_id: @workspace.id)
    assert_select "input[type=submit][value=Connect]", count: 0
    connect
    assert_equal DENIED, flash[:alert]
    post integration_credentials_path("bluesky"), params: {
      workspace_id: @workspace.id, registration_id: plugin_app_registrations(:bsky).id,
      credentials: { identifier: "me.test", app_password: "abcd-efgh" }
    }
    assert_equal DENIED, flash[:alert]
    assert_empty FakeAuthAddon.exchanged

    @member.access_groups.sole.update!(rules: [rule("view_accounts"), rule("manage_connections"), rule("manage_secrets")])
    get accounts_path(workspace_id: @workspace.id)
    assert_select "input[type=submit][value=Connect]"
    connect
    assert_match %r{\Ahttps://bsky\.social/oauth/authorize}, response.location
  end

  test "the callback is refused if the grant was removed while signing in at the provider" do
    assign(rule("manage_secrets"))
    sign_in_as users(:bob)
    connect
    state = URI.decode_www_form(URI(response.location).query).to_h.fetch("state")
    @member.access_groups.sole.update!(rules: [rule("view_accounts"), rule("manage_connections")])

    get integration_callback_path("bluesky"), params: { state: state, code: "token-1" }
    assert_equal DENIED, flash[:alert]
    refute SocialAccount.exists?(provider_account_id: "did:plc:new")
  end

  test "relay pull links need manage_secrets for all accounts" do
    assign(rule("manage_secrets", @account.id))
    sign_in_as users(:bob)
    assert_no_difference "IntegrationToken.count" do
      post integration_relay_links_path("bluesky"), params: { workspace_id: @workspace.id }
    end
    assert_equal DENIED, flash[:alert]
  end

  test "members without groups keep their role's connect access" do
    sign_in_as users(:bob)
    get accounts_path(workspace_id: @workspace.id)
    assert_select "input[type=submit][value=Connect]"
    assert_select "input[type=hidden][name=reauthorize][value=?]", @other.id.to_s
    connect
    assert_match %r{\Ahttps://bsky\.social/oauth/authorize}, response.location

    @member.update!(role: "viewer")
    connect
    assert_response :redirect
    refute_match %r{bsky\.social}, response.location
  end

  test "the migration grants manage_secrets to groups that could manage connections" do
    connections = @workspace.access_groups.create!(name: "Connections", rules: [rule("manage_connections")])
    scoped = @workspace.access_groups.create!(name: "Scoped", rules: [rule("manage_connections"), rule("manage_secrets", @account.id)])
    posts = @workspace.access_groups.create!(name: "Posts", rules: [rule("publish")])

    ActiveRecord::Migration.suppress_messages { AddManageSecretsPermission.new.migrate(:up) }
    assert_includes connections.reload.rules, rule("manage_secrets")
    assert_includes scoped.reload.rules, rule("manage_secrets")
    refute posts.reload.rules.any? { |item| item["permission"] == "manage_secrets" }
  end

  private

  def connect(**extra)
    post integration_connect_path("bluesky"), params: { workspace_id: @workspace.id, **extra }
  end

  def rule(permission, account_id = nil)
    { "permission" => permission, "effect" => "allow", "account_id" => account_id }
  end

  # One group with the Accounts page and manage_connections, plus the given rules.
  def assign(*rules)
    group = @workspace.access_groups.create!(name: "Connections", rules: [rule("view_accounts"), rule("manage_connections"), *rules])
    @member.update!(group_managed: true)
    @member.access_group_assignments.create!(workspace: @workspace, access_group: group)
  end
end

#
# ============================================================================
# GLOSSARY: ManageSecretsTest
# ============================================================================
#
# ManageSecretsTest (this file)
#   DENIED                    The Forbidden flash message.
#   connect(**extra)          Starts a Bluesky connection, or a reconnect with reauthorize:.
#   rule(permission, account_id = nil)  An allow rule; nil account means all accounts.
#   assign(*rules)            Puts bob in one group with the Accounts page, manage_connections and the rules.
#
#   test "a grant for one account shows Reconnect for that account only, and no Connect"
#   test "connecting a new account needs manage_secrets for all accounts"
#   test "the callback is refused if the grant was removed while signing in at the provider"
#   test "relay pull links need manage_secrets for all accounts"
#   test "members without groups keep their role's connect access"
#   test "the migration grants manage_secrets to groups that could manage connections"

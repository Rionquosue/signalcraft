# frozen_string_literal: true

require "test_helper"

# Interface permissions and default permission groups (11-6).
class InterfacePermissionsTest < ActionDispatch::IntegrationTest
  setup do
    @workspace = workspaces(:studio)
    @account = social_accounts(:studio_bluesky)
    @member = memberships(:bob_studio)
  end

  test "new workspaces receive the default groups, with account permissions for all accounts" do
    workspace = Workspace.create!(name: "Fresh")
    assert_equal ["Content creator", "Marketing manager", "Post manager", "Read-only reviewer", "Sales manager", "Super User"],
                 workspace.access_groups.order(:name).pluck(:name)
    post_manager = workspace.access_groups.find_by!(name: "Post manager")
    assert post_manager.rules.all? { |rule| rule["account_id"].nil? && rule["effect"] == "allow" }
    super_user = workspace.access_groups.find_by!(name: "Super User")
    assert_equal Access::WorkspacePolicy::WORKSPACE.size + Access::WorkspacePolicy::ACCOUNT.size, super_user.rules.size
  end

  test "a post manager sees posts and the queue, including accounts connected later, and nothing else" do
    assign_default("Post manager")
    later = @account.dup
    later.update!(provider_account_id: "connected-later", display_name: "Connected later")
    sign_in_as users(:bob)

    get root_path(workspace_id: @workspace.id)
    assert_response :success
    assert_includes response.body, "Connected later"
    %w[calendar drafts history media_assets].each do |page|
      get public_send("#{page}_path", workspace_id: @workspace.id)
      assert_response :success, page
    end
    assert_select "nav a.nav", text: /Insights|Accounts|Settings/, count: 0
    get insights_path(workspace_id: @workspace.id)
    assert_redirected_to root_path(workspace_id: @workspace.id)
    get customers_path(workspace_id: @workspace.id)
    assert_redirected_to root_path(workspace_id: @workspace.id)
    get settings_members_path(workspace_id: @workspace.id)
    assert_response :redirect
    assert Access::WorkspacePolicy.new(users(:bob), @workspace.id).accounts("publish").exists?(id: later.id)
  end

  test "group members see previews of media on posts they may see, but not other uploads" do
    assign_default("Post manager")
    bytes = Random.bytes(2000)
    shown = original_asset(bytes, name: "on-a-post.png")
    hidden = original_asset(Random.bytes(2000), name: "not-on-a-post.png")
    [shown, hidden].each { |asset| asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current) }
    target = new_target(account: @account, body: "Has a picture")
    PostMedia.create!(workspace_id: @workspace.id, post: target.post, media_asset: shown, position: 0)

    sign_in_as users(:bob)
    get media_asset_path(shown)
    assert_response :success
    assert_equal bytes, response.body.b
    get media_asset_path(hidden)
    assert_response :not_found
  end

  test "Library files lets a group member rename a file; Organise media alone does not" do
    asset = original_asset(Random.bytes(2000), name: "shared.png")
    asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    group = @workspace.access_groups.create!(name: "Organisers", rules: [rule("view_media"), rule("manage_media")])
    assign(group)
    sign_in_as users(:bob)

    patch media_asset_file_path(asset), params: { folder: "", name: "renamed.png" }
    assert_equal "shared.png", asset.reload.library_path

    group.update!(rules: group.rules + [rule("manage_library_files")])
    patch media_asset_file_path(asset), params: { folder: "", name: "renamed.png" }
    assert_equal "renamed.png", asset.reload.library_path
  end

  test "a sales manager lands on the first page they may open and can reach customers but not drafts" do
    assign_default("Sales manager")
    sign_in_as users(:bob)

    get root_path(workspace_id: @workspace.id)
    assert_redirected_to calendar_path(workspace_id: @workspace.id)
    get customers_path(workspace_id: @workspace.id)
    assert_response :success
    get drafts_path(workspace_id: @workspace.id)
    assert_redirected_to calendar_path(workspace_id: @workspace.id)
    get new_post_path(workspace_id: @workspace.id)
    assert_response :redirect
    assert_nil flash[:notice]
  end

  test "a member whose groups allow no page sees an explanation" do
    @member.update!(group_managed: true)
    sign_in_as users(:bob)
    get root_path(workspace_id: @workspace.id)
    assert_response :forbidden
    assert_select "h1", "No access yet"
  end

  test "members without groups keep their role's access; settings stay with owners" do
    sign_in_as users(:bob)
    %w[root calendar drafts media_assets history insights accounts].each do |page|
      get public_send("#{page}_path", workspace_id: @workspace.id)
      assert_response :success, page
    end
    get settings_members_path(workspace_id: @workspace.id)
    assert_response :redirect
    get edit_settings_workspace_path(workspace_id: @workspace.id)
    assert_response :redirect
  end

  test "settings tabs follow their own permissions" do
    group = @workspace.access_groups.create!(name: "Links", rules: [rule("manage_link_domains"), rule("view_queue")])
    assign(group)
    sign_in_as users(:bob)
    get settings_link_domains_path(workspace_id: @workspace.id)
    assert_response :success
    assert_select "nav.settings-tabs a", count: 1
    get settings_plugins_path(workspace_id: @workspace.id)
    assert_response :redirect
  end

  test "Deny stores no rule, and all-accounts grants are saved without an account" do
    sign_in_as users(:alice)
    post settings_access_groups_path(workspace_id: @workspace.id), params: {
      name: "Two-state", grants: { workspace: { view_queue: "allow", view_history: "" },
                                   all_accounts: { view_social: "allow", publish: "" } }
    }
    group = @workspace.access_groups.find_by!(name: "Two-state")
    assert_equal [["view_queue", nil], ["view_social", nil]], group.rules.map { |r| [r["permission"], r["account_id"]] }.sort
  end

  test "account rows covered by an all-accounts allow show Allow, locked" do
    group = @workspace.access_groups.create!(name: "Publishers", rules: [rule("publish")])
    sign_in_as users(:alice)
    get settings_members_path(workspace_id: @workspace.id, group: group.id)
    assert_select "input[name='grants[all_accounts][publish]'][value=allow][checked][data-action]"
    assert_select "tr.covered[data-cover-permission=publish] input[name=?][value=allow][checked][disabled]",
                  "grants[accounts][#{@account.id}][publish]"
    assert_select "tr:not(.covered)[data-cover-permission=view_social] input[name=?][value=''][checked]:not([disabled])",
                  "grants[accounts][#{@account.id}][view_social]"
  end

  test "copying a group makes a renamable copy with the same rules" do
    group = @workspace.access_groups.create!(name: "Editors", rules: [rule("view_queue")])
    sign_in_as users(:alice)
    post copy_settings_access_group_path(group, workspace_id: @workspace.id)
    copy = @workspace.access_groups.find_by!(name: "Editors (copy)")
    assert_equal group.rules, copy.rules
    assert_redirected_to settings_members_path(workspace_id: @workspace.id, group: copy.id, rename: 1, anchor: "permission-groups")
    post copy_settings_access_group_path(group, workspace_id: @workspace.id)
    assert @workspace.access_groups.exists?(name: "Editors (copy 2)")

    follow_redirect!
    assert_select "input[name=name][autofocus]"
  end

  test "owners can restore deleted default groups" do
    sign_in_as users(:alice)
    get settings_members_path(workspace_id: @workspace.id)
    assert_select "button", "Add default groups"
    post defaults_settings_access_groups_path(workspace_id: @workspace.id)
    assert_equal Access::DefaultGroups::TEMPLATES.keys.sort, @workspace.access_groups.pluck(:name).sort
    get settings_members_path(workspace_id: @workspace.id)
    assert_select "button", text: "Add default groups", count: 0
  end

  test "a delegated manager cannot grant all-accounts access they lack" do
    assign(@workspace.access_groups.create!(name: "Managers", rules: [
      rule("manage_access"), rule("view_social", @account.id)
    ]))
    sign_in_as users(:bob)
    assert_no_difference "AccessGroup.count" do
      post settings_access_groups_path(workspace_id: @workspace.id),
           params: { name: "Escalation", grants: { all_accounts: { view_social: "allow" } } }
    end
    post copy_settings_access_group_path(@workspace.access_groups.create!(name: "Everything", rules: [rule("view_social")]),
                                         workspace_id: @workspace.id)
    refute @workspace.access_groups.exists?(name: "Everything (copy)")
  end

  private

  def rule(permission, account_id = nil)
    { "permission" => permission, "effect" => "allow", "account_id" => account_id }
  end

  def assign(*groups)
    @member.update!(group_managed: true)
    groups.each { |group| @member.access_group_assignments.create!(workspace: @workspace, access_group: group) }
  end

  def assign_default(name)
    assign(@workspace.access_groups.create!(name: name, rules: Access::DefaultGroups.rules_for(name)))
  end
end

#
# ============================================================================
# GLOSSARY: InterfacePermissionsTest
# ============================================================================
#
# InterfacePermissionsTest (this file)
#   test "new workspaces receive the default groups, with account permissions for all accounts"
#   test "a post manager sees posts and the queue, including accounts connected later, and nothing else"
#   test "group members see previews of media on posts they may see, but not other uploads"
#   test "Library files lets a group member rename a file; Organise media alone does not"
#   test "a sales manager lands on the first page they may open and can reach customers but not drafts"
#   test "a member whose groups allow no page sees an explanation"
#   test "members without groups keep their role's access; settings stay with owners"
#   test "settings tabs follow their own permissions"
#   test "Deny stores no rule, and all-accounts grants are saved without an account"
#   test "account rows covered by an all-accounts allow show Allow, locked"
#   test "copying a group makes a renamable copy with the same rules"
#   test "owners can restore deleted default groups"
#   test "a delegated manager cannot grant all-accounts access they lack"
#   (private)
#   rule(permission, account_id = nil)  An allow rule; without an account it covers the workspace or all accounts.
#   assign(*groups)           Moves Bob's studio membership to groups and assigns `groups`.
#   assign_default(name)      Assigns a group built from a default template.

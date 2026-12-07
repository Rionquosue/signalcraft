# frozen_string_literal: true

require "test_helper"

class Settings::AccessGroupsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @workspace = workspaces(:studio)
    @visible = social_accounts(:studio_bluesky)
    @member = memberships(:bob_studio)
    @private = @visible.dup
    @private.update!(provider_account_id: "private-account", display_name: "Private destination")
  end

  test "owner configures account grants in Settings and hidden accounts stay private across requests" do
    hidden = new_target(account: @private, body: "private visibility marker")
    visible = new_target(account: @visible, body: "public visibility marker")
    mixed = new_target(account: @visible, body: "mixed visibility marker")
    mixed.post.post_targets.create!(workspace: @workspace, social_account: @private, state: "draft",
                                   mode: "queue", creator: users(:alice), updater: users(:alice))

    sign_in_as users(:alice)
    get settings_members_path(workspace_id: @workspace.id)
    assert_response :success
    assert_select "h2", "User management"
    post settings_access_groups_path(workspace_id: @workspace.id), params: {
      name: "Media Managers", grants: { accounts: { @visible.id => { view_social: "allow", edit_drafts: "allow",
                                                                    publish: "allow", view_conversions: "allow" } } }
    }
    assert_redirected_to settings_members_path(workspace_id: @workspace.id)
    group = @workspace.access_groups.find_by!(name: "Media Managers")
    patch groups_settings_member_path(@member, workspace_id: @workspace.id), params: { group_ids: [group.id] }
    assert @member.reload.group_managed?

    sign_in_as users(:bob)
    get accounts_path(workspace_id: @workspace.id)
    assert_response :success
    assert_select "#social_account_#{@visible.id}"
    assert_select "#social_account_#{@private.id}", count: 0
    assert_select "h2", text: "Stores", count: 0
    get root_path(workspace_id: @workspace.id)
    assert_response :success
    refute_includes response.body, @private.display_name
    get media_assets_path(workspace_id: @workspace.id)
    assert_response :success
    get drafts_path(workspace_id: @workspace.id)
    assert_response :success
    assert_includes response.body, visible.post.body
    refute_includes response.body, mixed.post.body
    get search_path(workspace_id: @workspace.id, q: "visibility marker")
    assert_response :success
    assert_includes response.body, visible.post.body
    refute_includes response.body, hidden.post.body
    refute_includes response.body, mixed.post.body
    get edit_post_path(hidden.post)
    assert_response :not_found
    post publish_now_post_target_path(hidden)
    assert_response :not_found
    post posts_path, params: { workspace_id: @workspace.id, account_ids: [@visible.id, @private.id], post: { body: "forged" } }
    assert_response :not_found
    get customers_path(workspace_id: @workspace.id)
    assert_response :redirect
  end

  test "a separate deny overrides a grant and an empty assignment removes access" do
    grant = create_group("Publishers", "view_social", "allow", @visible.id)
    deny = create_group("Privacy", "view_social", "deny", @visible.id)
    assign(grant, deny)

    sign_in_as users(:bob)
    get accounts_path(workspace_id: @workspace.id)
    assert_select "#social_account_#{@visible.id}", count: 0
    assign(grant)
    get accounts_path(workspace_id: @workspace.id)
    assert_select "#social_account_#{@visible.id}"
    sign_in_as users(:alice)
    patch groups_settings_member_path(@member, workspace_id: @workspace.id)
    sign_in_as users(:bob)
    get accounts_path(workspace_id: @workspace.id)
    assert_select "#social_account_#{@visible.id}", count: 0
  end

  test "a delegated manager cannot grant permission they do not have" do
    assign(create_group("Access managers", "manage_access", "allow"))
    sign_in_as users(:bob)
    get settings_members_path(workspace_id: @workspace.id)
    assert_response :success
    refute_includes response.body, @private.display_name
    assert_no_difference "AccessGroup.count" do
      post settings_access_groups_path(workspace_id: @workspace.id),
           params: { name: "Escalation", grants: { workspace: { view_finance: "allow" } } }
    end
    assert_response :redirect
  end

  test "draft-only access cannot change the contents of a scheduled target" do
    target = new_target(account: @visible, body: "Original")
    target.update_columns(state: "scheduled", mode: "now", due_at: 1.hour.from_now)
    assign(create_group("Readers", "view_social", "allow", @visible.id),
           create_group("Editors", "edit_drafts", "allow", @visible.id))

    sign_in_as users(:bob)
    patch autosave_post_path(target.post, format: :json), params: { body: "Changed", lock_version: target.post.lock_version }
    assert_response :forbidden
    patch post_target_path(target, format: :json), params: { post_target: { body: "Changed" }, lock_version: target.lock_version }
    assert_response :forbidden
    assert_equal "Original", target.reload.effective_body
  end

  test "server administrators can manage a workspace without a local membership" do
    users(:alice).update!(server_admin: true)
    sign_in_as users(:alice)
    get settings_members_path(workspace_id: workspaces(:other).id)
    assert_response :success
    assert_select "h2", "User management"
  end

  test "group models and database reject assigning grants across workspaces" do
    invalid = workspaces(:other).access_groups.new(name: "Invalid", rules: [rule("view_social", "allow", @visible.id)])
    refute invalid.valid?
    foreign = workspaces(:other).access_groups.create!(name: "Foreign")
    assert_raises ActiveRecord::InvalidForeignKey do
      AccessGroupAssignment.transaction(requires_new: true) do
        AccessGroupAssignment.create!(workspace: @workspace, membership: @member, access_group: foreign)
      end
    end
  end

  private

  def rule(permission, effect, account_id = nil)
    { "permission" => permission, "effect" => effect, "account_id" => account_id }
  end

  def create_group(name, permission, effect, account_id = nil)
    @workspace.access_groups.create!(name: name, rules: [rule(permission, effect, account_id)])
  end

  def assign(*groups)
    @member.update!(group_managed: true)
    @member.access_group_assignments.delete_all
    groups.each { |group| @member.access_group_assignments.create!(workspace: @workspace, access_group: group) }
  end
end

# frozen_string_literal: true

require "test_helper"

# Members, invitations, workspace settings and preferences (design specifications/11-6).
class Settings::MembersControllerTest < ActionDispatch::IntegrationTest
  def invite!(email, role: "editor")
    sign_in_as users(:alice)
    post settings_invitations_path, params: { workspace_id: workspaces(:studio).id, email: email, role: role }
    follow_redirect!
    css_select(".banner code").first.text
  end

  test "an owner's invitation link creates the account and joins once; revoked links fail" do
    link = invite!("new@example.com")
    path = URI(link).path
    delete session_path

    get path
    assert_select "input[name=display_name]"
    post path, params: { display_name: "New person", password: "a long enough passphrase" }
    user = User.find_by!(email: "new@example.com")
    membership = Membership.find_by!(user: user, workspace: workspaces(:studio))
    assert_equal "editor", membership.role
    assert membership.group_managed?
    assert_empty membership.access_groups

    get path
    assert_response :not_found
    assert_select "h1", "This invitation doesn't work"

    revoked = URI(invite!("later@example.com")).path
    Invitation.pending.find_by!(email: "later@example.com").then { |i| delete settings_invitation_path(i, workspace_id: workspaces(:studio).id) }
    get revoked
    assert_response :not_found
  end

  test "the last owner can't be demoted or removed; editors can't open members" do
    sign_in_as users(:alice)
    owner = Membership.find_by!(user: users(:alice), workspace: workspaces(:studio))
    patch settings_member_path(owner, workspace_id: workspaces(:studio).id), params: { role: "editor" }
    assert_match(/at least one owner/, flash[:alert])
    delete settings_member_path(owner, workspace_id: workspaces(:studio).id)
    assert Membership.exists?(owner.id)

    sign_in_as users(:bob)
    get settings_members_path(workspace_id: workspaces(:studio).id)
    assert_response :redirect
    assert_match(/role in this workspace/, flash[:alert])
  end

  test "owners change workspace settings; everyone sets their time format" do
    sign_in_as users(:alice)
    patch settings_workspace_path(workspace_id: workspaces(:studio).id),
          params: { workspace: { name: "Studio Two", reporting_currency: "EUR" } }
    assert_equal ["Studio Two", "EUR"], workspaces(:studio).reload.values_at(:name, :reporting_currency)
    assert_match(/recalculated/, flash[:notice])

    travel_to Time.utc(2026, 10, 23, 12, 0) do
      daily_slots!(channel_queues(:studio_bluesky), "09:30")
      queued_target(body: "Morning")
      patch preferences_path, params: { user: { time_format: "12h", timezone: "America/Toronto" } }
      get root_path
      assert_select ".card .time", /9:30 am/
    end
  end
end

#
# ============================================================================
# GLOSSARY: Settings::MembersControllerTest
# ============================================================================
#
# Settings::MembersControllerTest (this file)
#   invite!(email, role: "editor")
#   test "an owner's invitation link creates the account and joins once; revoked links fail"
#   test "the last owner can't be demoted or removed; editors can't open members"
#   test "owners change workspace settings; everyone sets their time format"

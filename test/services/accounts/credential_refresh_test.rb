# frozen_string_literal: true

require "test_helper"

# Credential refresh under the account lease (design specifications/02,
# Credential refresh).
class CredentialRefreshTest < ActiveSupport::TestCase
  SP = SignalCraft::SocialPublisher

  setup do
    use_fake_addon!("FakeAuthAddon")
    FakeAuthAddon.reset_auth!
    @account = social_accounts(:studio_bluesky)
    @account.update!(credentials: '{"token":"old"}', credentials_expires_at: 1.minute.from_now)
  end

  def refresh(owner: "worker-1") = Accounts::CredentialRefresh.new(@account, owner: owner).run

  test "stores new credentials, bumps the version and releases the lease" do
    version = @account.credentials_version
    refresh
    @account.reload
    assert_equal({ "token" => "refreshed-old" }, JSON.parse(@account.credentials))
    assert_equal version + 1, @account.credentials_version
    assert_equal 0, CredentialRefreshLease.count
  end

  test "another holder's live lease makes callers wait; an expired one is taken over" do
    CredentialRefreshLease.create!(social_account: @account, lease_owner: "worker-2", acquired_at: Time.current,
                                   lease_expires_at: 1.minute.from_now)
    assert_raises(Accounts::CredentialRefresh::Busy) { refresh }
    travel 2.minutes do
      refresh
    end
    assert_equal({ "token" => "refreshed-old" }, JSON.parse(@account.reload.credentials))
  end

  test "credentials changed by someone else during the refresh are not overwritten" do
    FakeAuthAddon.refresh_behaviour = lambda do |_context|
      SocialAccount.where(id: @account.id).update_all(credentials_version: 99)
      SP::CredentialSet.new(credentials: { "token" => "late" })
    end
    assert_raises(Accounts::CredentialRefresh::Lost) { refresh }
    assert_equal 0, CredentialRefreshLease.count
  end

  test "a rejected refresh asks for reconnection" do
    FakeAuthAddon.refresh_behaviour = ->(_) { raise SP::ReauthorizationRequired, "revoked" }
    assert_raises(SP::ReauthorizationRequired) { refresh }
    assert @account.reload.reauthorization_required?
    assert_equal 0, CredentialRefreshLease.count
  end

  test "due when credentials expire within the margin" do
    assert Accounts::CredentialRefresh.due?(@account)
    @account.credentials_expires_at = 1.hour.from_now
    refute Accounts::CredentialRefresh.due?(@account)
  end
end

#
# ============================================================================
# GLOSSARY: CredentialRefreshTest
# ============================================================================
#
# CredentialRefreshTest (this file)
#   SP
#   refresh(owner: "worker-1")
#   test "stores new credentials, bumps the version and releases the lease"
#   test "another holder's live lease makes callers wait; an expired one is taken over"
#   test "credentials changed by someone else during the refresh are not overwritten"
#   test "a rejected refresh asks for reconnection"
#   test "due when credentials expire within the margin"

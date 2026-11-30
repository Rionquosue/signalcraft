# frozen_string_literal: true

require "test_helper"

# The Bluesky addon (design specifications/02-5) end to end: connected with an
# app password through the Accounts flow, published by the dispatcher, against
# a fake PDS.
class BlueskyAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @pds = FakePds.new
    manifest = YAML.safe_load_file(Rails.root.join("plugins/bluesky/signalcraft_plugin.yml"))
    plugins(:bluesky).update!(manifest: manifest)
    plugin_app_registrations(:bsky).update_columns(instance_host: @pds.origin)
    WorkspacePlugin.find_or_create_by!(workspace: workspaces(:studio), plugin: plugins(:bluesky)) do |enablement|
      enablement.assign_attributes(enabled: true, settings_schema_version: 1)
    end
    @http = SignalCraft::HttpClient.new(allowed_private_hosts: ["127.0.0.1"])
    sign_in_as users(:bob)
  end

  teardown { @pds.stop }

# Addon contexts reach the fake PDS on loopback through this client.
def with_pds
  original = SignalCraft::HttpClient.method(:for_addons)
  http = @http
  SignalCraft::HttpClient.define_singleton_method(:for_addons) { http }
  yield
ensure
  SignalCraft::HttpClient.define_singleton_method(:for_addons, original)
end

  def connect!(password: FakePds::PASSWORD)
    with_pds do
      post integration_credentials_path("bluesky"), params: {
        workspace_id: workspaces(:studio).id, registration_id: plugin_app_registrations(:bsky).id,
        credentials: { identifier: "@#{FakePds::HANDLE}", app_password: password }
      }
    end
    SocialAccount.find_by(provider_account_id: FakePds::DID)
  end

  def publish!(account, text)
    target = new_target(account: account, body: text)
    target.post.update!(body: text)
    target.publish_now!(by: users(:bob))
    5.times do
      with_pds { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second if target.retry_wait? || target.awaiting_provider?
    end
    target.reload
  end

  test "connects with an app password and keeps it only for new sessions" do
    account = connect!
    assert_equal ["Tester", FakePds::HANDLE, "connected"], [account.display_name, account.handle, account.connection_status]
    credentials = JSON.parse(account.credentials)
    assert_equal [FakePds::DID, @pds.origin, FakePds::PASSWORD], credentials.values_at("did", "pds", "app_password")
    assert_in_delta 2.hours.from_now, account.credentials_expires_at, 60
  end

  test "a wrong app password is refused with a clear message" do
    assert_nil connect!(password: "wrong")
    assert_equal "Bluesky did not accept that handle and app password.", flash[:alert]
  end

  test "publishes a post with clickable links" do
    account = connect!
    text = "Café ☕ launch: https://example.com/a?b=1."
    target = publish!(account, text)

    assert target.published?, target.attributes.slice("state", "blocked_reason", "attention_reason").inspect
    record = @pds.records.sole[:value]
    assert_equal text, record["text"]
    facet = record["facets"].sole
    assert_equal "https://example.com/a?b=1", facet.dig("features", 0, "uri")
    assert_equal "https://example.com/a?b=1", text.byteslice(facet.dig("index", "byteStart")...facet.dig("index", "byteEnd"))
    assert_equal @pds.records.sole[:uri].split("/").last, target.remote_post_id
  end

  test "an expired session is refreshed, falling back to the app password" do
    account = connect!
    @pds.expire_access = true
    @pds.reject_refresh = true
    target = publish!(account, "After expiry")

    assert target.published?
    assert_includes @pds.calls.map(&:first), "com.atproto.server.refreshSession"
    assert_equal 2, @pds.calls.count { |method, _| method == "com.atproto.server.createSession" }
  end

  test "a lost response is reconciled from the account's records, not posted twice" do
    account = connect!
    @pds.drop_next_create = true
    target = publish!(account, "Lost in transit")

    assert target.published?, target.state
    assert_equal 1, @pds.records.size
  end

  test "rate limits wait until Bluesky's reset time" do
    account = connect!
    @pds.rate_limit_next = true
    target = new_target(account: account, body: "Busy")
    target.publish_now!(by: users(:bob))
    with_pds { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }

    assert target.reload.retry_wait?
    assert_in_delta 10.minutes.from_now, target.retry_at, 60
  end

  test "posts over 300 graphemes are refused before sending" do
    account = connect!
    target = publish!(account, "👍🏽" * 301)
    assert target.blocked_by_validation_failed?
    assert_empty @pds.records
  end
end

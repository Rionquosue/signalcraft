# frozen_string_literal: true

require "test_helper"

# The YouTube addon (design specifications/02-3) end to end against a fake API.
class YoutubeAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  CLIENT = { "youtube" => { "client_id" => "google-client", "client_secret" => "google-secret" } }.to_json

  setup do
    @api = FakeYoutube.new
    install_addon!("youtube")
    use_provider_endpoints("youtube" => { "api" => @api.origin, "analytics" => @api.origin, "token" => @api.origin, "authorize" => @api.origin })
    PluginAppRegistration.create!(plugin_id: "youtube", instance_host: @api.origin, credentials_source: "operator_config",
                                  redirect_uri: "https://localhost/integrations/youtube/callback")
    @http = loopback_http
    SignalcraftYoutube::Addon.chunk_bytes = 1000
    sign_in_as users(:bob)
  end

  teardown do
    @api.stop
    SignalcraftYoutube::Addon.chunk_bytes = nil
  end

  def with_youtube(&block) = with_settings(provider_app_credentials: CLIENT) { with_addon_http(@http, &block) }

  def connect!
    with_youtube do
      post integration_connect_path("youtube"), params: { workspace_id: workspaces(:studio).id }
      query = URI.decode_www_form(URI(response.location).query).to_h
      assert_equal ["offline", "S256"], query.values_at("access_type", "code_challenge_method")
      get integration_callback_path("youtube"), params: { state: query["state"], code: "good-code" }
    end
    SocialAccount.find_by!(provider_account_id: FakeYoutube::CHANNEL_ID)
  end

  def video!(size = 2500)
    asset = original_asset(Random.bytes(size), chunk: 700)
    asset.update!(state: "ready", content_type: "video/mp4", media_kind: "video", ready_at: Time.current)
    asset
  end

  def publish!(account, asset, text: "Launch video\nAll about it: https://example.com", rounds: 6)
    target = new_target(account: account, body: text)
    target.post.update!(body: text)
    target.post.update_shared_media!([{ media_asset: asset }], by: users(:bob))
    target.reload.publish_now!(by: users(:bob))
    rounds.times do
      with_youtube { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked? || target.failed? || target.needs_attention?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
    end
    target.reload
  end

  test "uploads in chunks with the first line as title and the text as description" do
    account = connect!
    assert_equal ["Studio Channel", "@studio"], [account.display_name, account.handle]
    asset = video!
    target = publish!(account, asset)

    assert target.published?, target.attributes.slice("state", "blocked_reason").inspect
    video = @api.videos.sole
    assert_equal stored_bytes(asset), video[:bytes]
    assert_equal ["Launch video", "Launch video\nAll about it: https://example.com", "public"],
                 [video[:metadata].dig("snippet", "title"), video[:metadata].dig("snippet", "description"),
                  video[:metadata].dig("status", "privacyStatus")]
    assert_equal ["vid1", "https://www.youtube.com/watch?v=vid1"], [target.remote_post_id, target.remote_url]
  end

  test "an interrupted upload resumes from YouTube's offset in the same session" do
    account = connect!
    @api.cut_after_chunks = 1
    asset = video!
    target = publish!(account, asset)

    assert target.published?, target.attributes.slice("state", "blocked_reason", "attention_reason").inspect
    assert_equal 1, @api.sessions.size, "the session is reused"
    assert_equal stored_bytes(asset), @api.videos.sole[:bytes]
    assert_includes @api.calls.map(&:last), "bytes */2500"
  end

  test "a lost final response is reconciled from the uploads playlist" do
    account = connect!
    @api.drop_final_response = true
    target = publish!(account, video!)
    assert target.published?, target.state
    assert_equal ["vid1", 1], [target.remote_post_id, @api.videos.size]
  end

  test "the project's daily quota is shared: exhaustion waits until the reset" do
    account = connect!
    @api.quota_exceeded = true
    target = publish!(account, video!, rounds: 1)
    assert target.retry_wait?
    pacific = target.retry_at.in_time_zone("America/Los_Angeles")
    assert_equal [0, 0], [pacific.hour, pacific.min], "the next midnight Pacific"
    throttle = ProviderThrottle.find_by(plugin_id: "youtube")
    assert_equal "provider_app", throttle.scope
  end

  test "the title setting wins over the first line" do
    account = connect!
    WorkspacePlugin.find_by(plugin_id: "youtube").update_settings!({ "title" => "Custom title", "privacy_status" => "unlisted" },
                                                                    by: users(:alice))
    publish!(account, video!)
    metadata = @api.videos.sole[:metadata]
    assert_equal ["Custom title", "unlisted"], [metadata.dig("snippet", "title"), metadata.dig("status", "privacyStatus")]
  end
  test "analytics are mapped, with watch minutes converted to seconds" do
    target = publish!(connect!, video!)
    metrics = poll_metrics!(target, @http)
    assert_equal [1500.0, "views"], metrics["views"]
    assert_equal [6.0, "comments"], metrics["replies"]
    assert_equal [750.0, "estimatedMinutesWatched"], metrics["total_watch_seconds"]
  end
end

#
# ============================================================================
# GLOSSARY: YoutubeAddonTest
# ============================================================================
#
# YoutubeAddonTest (this file)
#   CLIENT
#   with_youtube(&block)
#   connect!
#   video!(size = 2500)
#   publish!(account, asset, text:, rounds:)
#   test "uploads in chunks with the first line as title and the text as description"
#   test "an interrupted upload resumes from YouTube's offset in the same session"
#   test "a lost final response is reconciled from the uploads playlist"
#   test "the project's daily quota is shared: exhaustion waits until the reset"
#   test "the title setting wins over the first line"
#   test "analytics are mapped, with watch minutes converted to seconds"

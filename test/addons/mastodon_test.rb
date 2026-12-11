# frozen_string_literal: true

require "test_helper"

# The Mastodon addon (design specifications/02-6) end to end against a fake
# server: app registration per server, PKCE sign-in, limits, idempotent
# statuses and reconciliation.
class MastodonAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @server = FakeMastodon.new
    @plugin = install_addon!("mastodon")
    @http = loopback_http
    sign_in_as users(:bob)
  end

  teardown { @server.stop }

  def connect!(code: "good-code")
    with_addon_http(@http) do
      post integration_connect_path("mastodon"), params: { workspace_id: workspaces(:studio).id, instance_host: @server.origin }
      return nil unless response.location.to_s.start_with?(@server.origin)

      query = URI.decode_www_form(URI(response.location).query).to_h
      @authorize = query
      get integration_callback_path("mastodon"), params: { state: query["state"], code: code }
    end
    SocialAccount.find_by(provider_account_id: FakeMastodon::ACCOUNT_ID)
  end

  def publish!(account, text, options: nil)
    target = new_target(account: account, body: text)
    target.post.update!(body: text)
    target.edit_for_platform!(by: users(:bob), provider_options: options) if options
    target.publish_now!(by: users(:bob))
    3.times do
      with_addon_http(@http) { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
    end
    target.reload
  end

  test "registers one app per server, signs in with PKCE and reads the server's limits" do
    account = connect!
    assert_equal ["Writer", "writer@127.0.0.1", "connected"], [account.display_name, account.handle, account.connection_status]
    assert_equal 500, account.capabilities["max_characters"]
    registration = account.plugin_app_registration
    assert_equal ["stored", "client-1"], [registration.credentials_source, JSON.parse(registration.client_credentials)["client_id"]]
    assert_equal "S256", @authorize["code_challenge_method"]
    verifier = @server.token_requests.sole["code_verifier"]
    assert_equal @authorize["code_challenge"], Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)

    connect!
    assert_equal 1, @server.apps.size, "the server's app registration is reused"
  end

  test "an unallowlisted plain-HTTP server cannot be connected" do
    with_addon_http(SignalCraft::HttpClient.new) do
      post integration_connect_path("mastodon"), params: { workspace_id: workspaces(:studio).id, instance_host: @server.origin }
    end
    assert_match(/isn't set up/, flash[:alert])
    assert_empty @server.apps
  end

  test "publishes with the workspace's visibility and the target's idempotency key" do
    account = connect!
    WorkspacePlugin.find_by(plugin: @plugin).update_settings!({ "visibility" => "unlisted", "content_warning" => "Launch" },
                                                             by: users(:alice))
    target = publish!(account, "Hello fediverse https://example.com/x")

    assert target.published?, target.state
    status = @server.statuses.sole
    assert_equal ["unlisted", "Launch"], status.values_at("visibility", "spoiler_text")
    assert_equal status["id"], target.remote_post_id
  end

  test "a post's own visibility and content warning win over the workspace's (11-2)" do
    account = connect!
    WorkspacePlugin.find_by(plugin: @plugin).update_settings!({ "visibility" => "public", "content_warning" => "Launch" },
                                                             by: users(:alice))
    target = publish!(account, "Just for followers", options: { "visibility" => "private" })

    assert target.published?, target.state
    assert_equal ["private", "Launch"], @server.statuses.sole.values_at("visibility", "spoiler_text")
  end

  test "a lost response is reconciled from recent statuses" do
    account = connect!
    @server.drop_next_status = true
    target = publish!(account, "Lost status")
    assert target.published?, target.state
    assert_equal 1, @server.statuses.size
  end

  test "a server error after posting is reconciled, not posted twice" do
    account = connect!
    @server.drop_next_status = :gateway
    target = publish!(account, "Gateway hiccup")
    assert target.published?, target.state
    assert_equal 1, @server.statuses.size
  end

  test "the server's character limit is enforced, counting links as 23 characters" do
    @server.max_characters = 40
    account = connect!
    assert_equal 40, SignalcraftMastodon::Addon.length("Short text, then https://example.com/a/very/long/path")
    target = publish!(account, "#{'x' * 30} https://example.com/a/very/long/path")
    assert target.blocked_by_validation_failed?
    assert_empty @server.statuses
  end

  test "a revoked token asks for reconnection" do
    account = connect!
    @server.revoked = true
    target = publish!(account, "After revocation")
    assert target.blocked_by_reauthorization_required?
    assert account.reload.reauthorization_required?
  end
  def image!(bytes:, type: "image/png", width: 800, height: 600)
    asset = original_asset(bytes)
    asset.update!(state: "ready", content_type: type, media_kind: "image", ready_at: Time.current,
                  metadata: { "width" => width, "height" => height })
    asset
  end

  def publish_media!(account, assets, alt:)
    target = new_target(account: account, body: "Pictures")
    target.post.update!(body: "Pictures")
    target.post.update_shared_media!(assets.map { |asset| { media_asset: asset, alt_text: alt } }, by: users(:bob))
    matches = Publishing::RepostReview.find_matches(target.reload)
    if matches.any?
      post approve_repost_post_target_path(target), params: { review: Publishing::RepostReview.approval_key(target, matches) }
    end
    dispatch_media_target!(target)
  end

  def dispatch_media_target!(target)
    target.reload.publish_now!(by: users(:bob))
    4.times do
      with_addon_http(@http) { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
    end
    target
  end

  test "media is uploaded with its description; large files are polled until processed" do
    account = connect!
    small = image!(bytes: Random.bytes(1000))
    large = image!(bytes: Random.bytes(9000))
    target = publish_media!(account, [small, large], alt: "Two pictures")

    assert target.published?, target.attributes.slice("state", "blocked_reason").inspect
    assert_equal [stored_bytes(small), stored_bytes(large)], @server.media.values.map { |m| m[:bytes] }
    assert_equal ["Two pictures"], @server.media.values.map { |m| m[:description] }.uniq
    assert_equal @server.media.keys, @server.statuses.sole["media_ids"]
    assert_includes @server.calls, ["GET", "/api/v1/media/#{@server.media.keys.last}"]
    assert_equal 0, target.publish_attempts.where(state: "failed").count
  end

  test "audio posts publish each verified attachment through Mastodon's media API" do
    account = connect!
    formats = { "aac" => "audio/aac", "flac" => "audio/flac", "m4a" => "audio/mp4",
                "mp3" => "audio/mpeg", "ogg" => "audio/ogg", "opus" => "audio/ogg",
                "wav" => "audio/wav" }
    formats.each do |extension, type|
      name = "sample.#{extension}"
      bytes = File.binread(Rails.root.join("tests", "fixtures", "audio", name))
      asset = original_asset(bytes)
      asset.update!(state: "ready", media_kind: "audio", content_type: type,
                    original_filename: name, ready_at: Time.current)

      body = "Audio fixture #{extension}"
      post posts_path, params: { workspace_id: account.workspace_id, account_ids: [account.id],
                                 media_ids: [asset.id], post: { body: body } }
      assert_response :redirect
      draft = Post.find_by!(body: body)
      assert_equal asset, draft.post_media.sole.media_asset

      target = dispatch_media_target!(draft.post_targets.sole)
      assert target.published?, "#{name}: #{target.attributes.slice('state', 'blocked_reason').inspect}"
      status = @server.statuses.last
      assert_equal target.remote_post_id, status["id"]
      assert_equal "<p>#{body}</p>", status["content"]
      media = @server.media.fetch(status.fetch("media_ids").sole)
      assert_equal type, media[:type]
      assert_equal bytes, media[:bytes]
    end
  end

  test "a reused upload gets this post's alt text" do
    account = connect!
    picture = image!(bytes: Random.bytes(1000))
    publish_media!(account, [picture], alt: "First")
    publish_media!(account, [picture], alt: "Second")

    assert_equal 1, @server.media.size, "the ready upload is reused"
    assert_equal "Second", @server.media.values.sole[:description]
  end

  test "an image over the server's limit is sent as an adjusted copy" do
    @server.image_size_limit = 500
    account = connect!
    picture = image!(bytes: Random.bytes(1000), width: 4000, height: 3000)
    target = new_target(account: account, body: "Big")
    target.post.update_shared_media!([{ media_asset: picture }], by: users(:bob))
    target.reload.publish_now!(by: users(:bob))
    with_addon_http(@http) { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }

    assert target.reload.retry_wait?
    assert_equal({ "width" => 2560, "height" => 1920, "fit" => "contain", "jpeg_quality" => 85 }, ProcessingRequest.sole.parameters)
  end
  test "metrics come from the status, with Mastodon's names" do
    target = publish!(connect!, "Measured status")
    metrics = poll_metrics!(target, @http)
    assert_equal [5.0, "favourites_count"], metrics["likes"]
    assert_equal [3.0, "reblogs_count"], metrics["reposts"]
    refute metrics.key?("quotes"), "not reported is not zero"
  end
end

#
# ============================================================================
# GLOSSARY: MastodonAddonTest
# ============================================================================
#
# MastodonAddonTest (this file)
#   connect!(code: "good-code")
#   publish!(account, text, options: nil)
#   test "registers one app per server, signs in with PKCE and reads the server's limits"
#   test "an unallowlisted plain-HTTP server cannot be connected"
#   test "publishes with the workspace's visibility and the target's idempotency key"
#   test "a post's own visibility and content warning win over the workspace's (11-2)"
#   test "a lost response is reconciled from recent statuses"
#   test "a server error after posting is reconciled, not posted twice"
#   test "the server's character limit is enforced, counting links as 23 characters"
#   test "a revoked token asks for reconnection"
#   image!(bytes:, type: "image/png", width: 800, height: 600)
#   publish_media!(account, assets, alt:)
#   dispatch_media_target!(target)  Publishes now and runs the dispatcher until the target settles.
#   test "media is uploaded with its description; large files are polled until processed"
#   test "audio posts publish each verified attachment through Mastodon's media API"
#   test "a reused upload gets this post's alt text"
#   test "an image over the server's limit is sent as an adjusted copy"
#   test "metrics come from the status, with Mastodon's names"

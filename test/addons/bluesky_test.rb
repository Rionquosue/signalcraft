# frozen_string_literal: true

require "test_helper"

# The Bluesky addon (design specifications/02-5) end to end: connected with an
# app password through the Accounts flow, published by the dispatcher, against
# a fake PDS.
class BlueskyAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include RealEncoderTest

  setup do
    @pds = FakePds.new
    manifest = YAML.safe_load_file(Rails.root.join("plugins/bluesky/signalcraft_plugin.yml"))
    plugins(:bluesky).update!(manifest: manifest)
    plugin_app_registrations(:bsky).update_columns(instance_host: @pds.origin)
    WorkspacePlugin.find_or_create_by!(workspace: workspaces(:studio), plugin: plugins(:bluesky)) do |enablement|
      enablement.assign_attributes(enabled: true, settings_schema_version: 1)
    end
    @http = loopback_http
    sign_in_as users(:bob)
  end

  teardown { @pds.stop }

  def with_pds(&block)
    with_addon_http(@http, &block)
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

  def complete_variant!(request, bytes, metadata:, byte_size: bytes.bytesize)
    source = request.source_asset
    variant = MediaAsset.create!(workspace: source.workspace, kind: "variant", source_asset: source, variant_key: request.variant_key,
                                 source_protection_declared: false, state: "uploading", byte_size: byte_size)
    variant.update!(state: "ready", sha256: Digest::SHA256.digest(bytes), content_type: "image/jpeg", media_kind: "image",
                    ready_at: Time.current, metadata: metadata,
                    library_path: library_file("photo_modified_#{SecureRandom.hex(3)}.jpg", bytes))
    request.update!(state: "completed", result_asset: variant, completed_at: Time.current)
    variant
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

  test "a server error after posting is reconciled, not posted twice" do
    account = connect!
    @pds.drop_next_create = :gateway
    target = publish!(account, "Gateway hiccup")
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
  def image!(bytes: Random.bytes(4000), width: 800, height: 600, type: "image/png")
    asset = original_asset(bytes)
    asset.update!(state: "ready", content_type: type, media_kind: "image", ready_at: Time.current,
                  metadata: { "width" => width, "height" => height })
    asset
  end

  def post_with_media!(account, assets, alt: "A diagram")
    target = new_target(account: account, body: "With media")
    target.post.update!(body: "With media")
    target.post.update_shared_media!(assets.map { |asset| { media_asset: asset, alt_text: alt } }, by: users(:bob))
    target.reload.publish_now!(by: users(:bob))
    target
  end

  def dispatch! = with_pds { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }

  test "images are uploaded as blobs and embedded with alt text and aspect ratio" do
    account = connect!
    asset = image!
    target = post_with_media!(account, [asset])
    dispatch!

    assert target.reload.published?, target.attributes.slice("state", "blocked_reason").inspect
    assert_equal stored_bytes(asset), @pds.blobs.sole[:bytes]
    embed = @pds.records.sole[:value]["embed"]
    assert_equal "app.bsky.embed.images", embed["$type"]
    assert_equal [{ "$link" => "bafk1" }, "A diagram", { "width" => 800, "height" => 600 }],
                 embed["images"].sole.values_at("image", "alt", "aspectRatio").then { |img, alt, ratio| [img["ref"], alt, ratio] }
    assert RemoteMediaHandle.find_by(media_asset: asset).usable?
  end

  test "a large image waits for an adjusted copy, which is what gets sent" do
    account = connect!
    original = image!(width: 4000, height: 3000)
    target = post_with_media!(account, [original])
    dispatch!

    assert target.reload.retry_wait?, target.state
    request = ProcessingRequest.sole
    assert_equal ["resize", "jpg", { "width" => 2000, "height" => 1500, "fit" => "contain", "jpeg_quality" => 80 }],
                 [request.operation, request.output_format, request.parameters]
    assert_empty @pds.blobs

    variant_bytes = Random.bytes(3000)
    variant = MediaAsset.create!(workspace: original.workspace, kind: "variant", source_asset: original, variant_key: request.variant_key,
                                 source_protection_declared: false, state: "uploading", byte_size: variant_bytes.bytesize)
    variant.update!(state: "ready", sha256: Digest::SHA256.digest(variant_bytes), content_type: "image/jpeg", media_kind: "image",
                    ready_at: Time.current, library_path: library_file("photo_modified_jpg_2000x1500.jpg", variant_bytes))
    request.update!(state: "completed", result_asset: variant, completed_at: Time.current)
    travel_to target.retry_at + 1.second
    dispatch!

    assert target.reload.published?, target.state
    assert_equal ["bluesky"], variant.targets.pluck(:plugin_id), "the version is indexed as made for Bluesky"
    assert_equal [variant_bytes, "image/jpeg"], @pds.blobs.sole.values_at(:bytes, :content_type)
    assert_equal 0, target.publish_attempts.where(state: "failed").count, "waiting is not a failed attempt"
  end

  test "real_encoder uploads the actual JPEG made from an oversized PNG" do
    directory = real_encoder_directory
    account = connect!
    bytes = File.binread(directory.join("large.png"))
    original = original_asset(bytes, type: "image/png", name: "large.png")
    original.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current,
                     metadata: { "width" => 2400, "height" => 1600 })
    target = post_with_media!(account, [original])
    dispatch!

    assert target.reload.retry_wait?, target.state
    assert_empty @pds.blobs
    request = original.processing_requests.sole
    assert_equal ["resize", "jpg"], [request.operation, request.output_format]
    variant = run_real_encoder!(request)
    travel_to [target.retry_at, Time.current].max + 1.second
    dispatch!

    assert target.reload.published?, target.attributes.slice("state", "blocked_reason").inspect
    uploaded, type = @pds.blobs.sole.values_at(:bytes, :content_type)
    assert_equal [stored_bytes(variant), "image/jpeg"], [uploaded, type]
    File.binwrite(directory.join("bluesky-auto.jpg"), uploaded)
  end

  test "a copy still over the byte limit gets a smaller copy, which is what gets sent" do
    account = connect!
    original = image!(width: 4000, height: 3000)
    target = post_with_media!(account, [original])
    dispatch!
    first = ProcessingRequest.sole
    heavy = complete_variant!(first, Random.bytes(3000), byte_size: 1_400_000, metadata: { "width" => 2000, "height" => 1500 })
    travel_to target.reload.retry_at + 1.second
    dispatch!

    assert target.reload.retry_wait?, target.state
    second = ProcessingRequest.where.not(id: first.id).sole
    assert_equal heavy, second.source_asset, "the copy is made from the first copy"
    assert_equal({ "width" => 1603, "height" => 1202, "fit" => "contain", "jpeg_quality" => 80 }, second.parameters,
                 "shrunk in proportion to its bytes, with a margin")
    light_bytes = Random.bytes(2000)
    complete_variant!(second, light_bytes, metadata: { "width" => 1603, "height" => 1202 })
    travel_to target.reload.retry_at + 1.second
    dispatch!

    assert target.reload.published?, target.state
    assert_equal light_bytes, @pds.blobs.sole[:bytes]
    assert_equal({ "width" => 1603, "height" => 1202 }, @pds.records.sole[:value]["embed"]["images"].sole["aspectRatio"])
  end

  test "a copy made before copies recorded their size is measured from its request" do
    account = connect!
    original = image!(width: 4000, height: 3000)
    target = post_with_media!(account, [original])
    dispatch!
    first = ProcessingRequest.sole
    complete_variant!(first, Random.bytes(3000), byte_size: 1_400_000, metadata: nil)
    travel_to target.reload.retry_at + 1.second
    dispatch!

    second = ProcessingRequest.where.not(id: first.id).sole
    assert_equal [1603, 1202], second.parameters.values_at("width", "height")
  end

  test "a copy that can't be made blocks the post instead of being tried again and again" do
    account = connect!
    original = image!(width: 4000, height: 3000)
    target = post_with_media!(account, [original])
    dispatch!
    ProcessingRequest.sole.update!(state: "failed", error_code: "processing_failed", retryable: true, next_attempt_at: nil)
    travel_to target.reload.retry_at + 1.second
    dispatch!

    assert target.reload.blocked?, target.state
    assert_equal "media_unavailable", target.blocked_reason
    assert_equal 1, ProcessingRequest.count, "no new copy is requested for the same publish request"
  end

  test "a protected image that would need adjusting is blocked, never altered" do
    account = connect!
    original = image!(width: 4000, height: 3000)
    original.declare_protection!(by: users(:bob))
    target = post_with_media!(account, [original])
    dispatch!

    assert target.reload.blocked_by_protected_media_incompatible?
    assert_empty ProcessingRequest.all
    assert_empty @pds.records
  end
  test "metrics come from the post view" do
    target = publish!(connect!, "Measured post")
    assert_equal 1.hour, target.metrics_next_poll_at - target.published_at
    metrics = poll_metrics!(target, @http)
    assert_equal({ "likes" => [7.0, "likeCount"], "replies" => [2.0, "replyCount"], "reposts" => [1.0, "repostCount"],
                   "quotes" => [0.0, "quoteCount"] }, metrics)
    assert_equal 6.hours, target.reload.metrics_next_poll_at - target.published_at
  end

  def video!(bytes: Random.bytes(6000))
    asset = original_asset(bytes, name: "clip.mp4", type: "video/mp4")
    asset.update!(state: "ready", content_type: "video/mp4", media_kind: "video", ready_at: Time.current,
                  metadata: { "width" => 1280, "height" => 720, "duration_seconds" => 30 })
    asset
  end

  test "a video is streamed to the video service, polled until processed and embedded with alt text (11-9)" do
    use_provider_endpoints("bluesky" => { "video" => @pds.origin })
    account = connect!
    asset = video!
    target = post_with_media!(account, [asset], alt: "A short clip")
    4.times do
      dispatch!
      break if target.reload.published? || target.blocked?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 6.seconds
    end

    assert target.published?, target.state
    video = @pds.videos.sole
    assert_equal [stored_bytes(asset), "video/mp4", FakePds::DID], [video[:bytes], video[:content_type], video[:query]["did"]]
    embed = @pds.records.sole[:value]["embed"]
    assert_equal ["app.bsky.embed.video", "bafkvideo", "A short clip", 1280],
                 [embed["$type"], embed.dig("video", "ref", "$link"), embed["alt"], embed.dig("aspectRatio", "width")]
  end

  test "the daily video limit makes the post wait instead of failing (11-9)" do
    use_provider_endpoints("bluesky" => { "video" => @pds.origin })
    @pds.video_limit_reached = true
    account = connect!
    target = post_with_media!(account, [video!])
    dispatch!

    refute target.reload.published?
    assert_empty @pds.videos
    assert target.retry_at.nil? || target.retry_at > Time.current
    refute target.failed?
  end


  test "atproto OAuth: handle to PDS and authorization server, PAR with PKCE and DPoP, then DPoP-bound publishing (11-9)" do
    use_provider_endpoints("bluesky" => { "plc" => @pds.origin })
    with_settings(tracked_links: "on") do
      with_pds do
        post integration_connect_path("bluesky"), params: { workspace_id: workspaces(:studio).id,
                                                            registration_id: plugin_app_registrations(:bsky).id,
                                                            handle: "@#{FakePds::HANDLE}" }
      end
      assert_match %r{/oauth/authorize\?}, response.location
      par = @pds.pars.sole
      assert_equal ["S256", FakePds::HANDLE, "atproto transition:generic"], par.values_at("code_challenge_method", "login_hint", "scope")
      request_uri = URI.decode_www_form(URI(response.location).query).to_h["request_uri"]

      with_pds do
        get integration_callback_path("bluesky"), params: { state: par["state"], code: @pds.approve(request_uri), iss: @pds.origin }
      end
    end
    account = SocialAccount.find_by!(provider_account_id: FakePds::DID)
    credentials = JSON.parse(account.credentials)
    assert_equal ["oauth", FakePds::DID, @pds.origin], credentials.values_at("auth", "did", "pds")
    assert credentials["dpop_jwk"]["d"], "the DPoP key is kept, encrypted, with the account"

    target = publish!(account, "Signed in with OAuth")
    assert target.published?, target.state
    assert_equal "Signed in with OAuth", @pds.records.sole[:value]["text"]
  end

  test "atproto OAuth tokens are refreshed with DPoP; a refused refresh asks to reconnect (11-9)" do
    oauth = SignalcraftBluesky::OAuth.new(@http)
    dpop = SignalcraftBluesky::Dpop.generate
    token = with_pds { @http.post("#{@pds.origin}/oauth/token", form: { grant_type: "refresh_token", refresh_token: "none" }) }
    assert_equal 400, token.status, "a proof is required"

    # Start a session the fake knows, then refresh it.
    @pds.instance_variable_set(:@refresh, "ort-start")
    credentials = { "auth" => "oauth", "did" => FakePds::DID, "handle" => FakePds::HANDLE, "pds" => @pds.origin,
                    "refresh_jwt" => "ort-start", "dpop_jwk" => dpop.private_jwk, "token_endpoint" => "#{@pds.origin}/oauth/token",
                    "client_id" => "https://example.test/integrations/bluesky/client-metadata.json" }
    renewed = with_pds { oauth.refresh(credentials) }
    assert_match(/\Aoat-/, renewed.credentials["access_token"])
    assert_equal "refresh_token", @pds.token_requests.last["grant_type"]

    @pds.reject_refresh = true
    assert_raises(SignalCraft::SocialPublisher::ReauthorizationRequired) { with_pds { oauth.refresh(renewed.credentials) } }
  end

  test "the client metadata document is public (11-9)" do
    delete session_path
    get integration_client_metadata_path("bluesky")
    assert_response :success
    assert_equal [true, "none"], response.parsed_body.values_at("dpop_bound_access_tokens", "token_endpoint_auth_method")
    assert_match %r{/integrations/bluesky/client-metadata.json\z}, response.parsed_body["client_id"]
  end

end

#
# ============================================================================
# GLOSSARY: BlueskyAddonTest
# ============================================================================
#
# BlueskyAddonTest (this file)
#   with_pds(&block)
#   connect!(password: FakePds::PASSWORD)
#   publish!(account, text)
#   complete_variant!(request, bytes, metadata:, byte_size: bytes.bytesize)  Finishes a processing request with
#                             a prepared copy, as the media service would.
#   test "connects with an app password and keeps it only for new sessions"
#   test "a wrong app password is refused with a clear message"
#   test "publishes a post with clickable links"
#   test "an expired session is refreshed, falling back to the app password"
#   test "a lost response is reconciled from the account's records, not posted twice"
#   test "a server error after posting is reconciled, not posted twice"
#   test "rate limits wait until Bluesky's reset time"
#   test "posts over 300 graphemes are refused before sending"
#   image!(bytes: Random.bytes(4000), width: 800, height: 600, type: "image/png")
#   post_with_media!(account, assets, alt: "A diagram")
#   dispatch!
#   test "images are uploaded as blobs and embedded with alt text and aspect ratio"
#   test "a large image waits for an adjusted copy, which is what gets sent"
#   test "real_encoder uploads the actual JPEG made from an oversized PNG"
#   test "a copy still over the byte limit gets a smaller copy, which is what gets sent"
#   test "a copy made before copies recorded their size is measured from its request"
#   test "a copy that can't be made blocks the post instead of being tried again and again"
#   test "a protected image that would need adjusting is blocked, never altered"
#   test "metrics come from the post view"
#   video!(bytes: Random.bytes(6000))
#   test "a video is streamed to the video service, polled until processed and embedded with alt text (11-9)"
#   test "the daily video limit makes the post wait instead of failing (11-9)"
#   test "atproto OAuth: handle to PDS and authorization server, PAR with PKCE and DPoP, then DPoP-bound
#      publishing (11-9)"
#   test "atproto OAuth tokens are refreshed with DPoP; a refused refresh asks to reconnect (11-9)"
#   test "the client metadata document is public (11-9)"

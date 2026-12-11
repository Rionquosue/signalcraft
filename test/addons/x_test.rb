# frozen_string_literal: true

require "test_helper"

# The X addon (design specifications/02-4) end to end against a fake API:
# operator-registered app, PKCE, budgets, media and reconciliation.
class XAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include RealEncoderTest

  CLIENT = { "x" => { "client_id" => "operator-client", "client_secret" => "operator-secret" } }.to_json

  setup do
    @api = FakeX.new
    @plugin = install_addon!("x")
    use_provider_endpoints("x" => { "api" => @api.origin, "authorize" => @api.origin })
    PluginAppRegistration.create!(plugin_id: "x", instance_host: @api.origin, credentials_source: "operator_config",
                                  redirect_uri: "https://localhost/integrations/x/callback")
    @http = loopback_http
    sign_in_as users(:bob)
  end

  teardown do
    @api.stop
    SignalcraftX::Addon.chunk_bytes = nil
    SignalcraftX::Addon.segments_per_call = nil
  end

  def with_x(budget: 25_000_000, &block)
    with_settings(provider_app_credentials: CLIENT, provider_budgets: budget ? { "x" => budget } : {}) do
      with_addon_http(@http, &block)
    end
  end

  def connect!
    with_x do
      post integration_connect_path("x"), params: { workspace_id: workspaces(:studio).id }
      state = URI.decode_www_form(URI(response.location).query).to_h["state"]
      get integration_callback_path("x"), params: { state: state, code: "good-code" }
    end
    account = SocialAccount.find_by!(provider_account_id: FakeX::USER_ID)
    account
  end

  def run_until_done(target, budget: 25_000_000, rounds: 8)
    rounds.times do
      with_x(budget: budget) { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked? || target.needs_attention?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
    end
    target.reload
  end

  def post!(account, text, media: [])
    target = new_target(account: account, body: text)
    target.post.update!(body: text)
    target.post.update_shared_media!(media.map { |asset| { media_asset: asset, alt_text: "Alt" } }, by: users(:bob)) if media.any?
    target.reload.publish_now!(by: users(:bob))
    target
  end

  def ready!(bytes, kind:, type:)
    asset = original_asset(bytes, chunk: 1000, type: type)
    asset.update!(state: "ready", content_type: type, media_kind: kind, ready_at: Time.current,
                  metadata: { "width" => 640, "height" => 360 })
    asset
  end

  test "connects through the operator's app with PKCE and Basic client authentication" do
    account = connect!
    assert_equal ["Poster", "poster"], [account.display_name, account.handle]
    exchange = @api.token_requests.sole
    assert_equal ["authorization_code", "operator-client"], exchange.values_at("grant_type", "client_id")
    assert_equal "Basic #{Base64.strict_encode64('operator-client:operator-secret')}", exchange["authorization"]
    assert exchange["code_verifier"].present?
    assert_in_delta 2.hours.from_now, account.credentials_expires_at, 60
  end

  test "posts reserve their cost against the month's budget; links cost more" do
    account = connect!
    run_until_done(post!(account, "Plain post"))
    run_until_done(post!(account, "With a link https://example.com"))

    usage = ProviderUsage.sole
    assert_equal [0, 215_000, 2], [usage.reserved_cost_micros, usage.committed_cost_micros, usage.billable_requests]
    assert_equal 2, @api.posts.size
  end

  test "without a budget, or over it, X posts are blocked before anything is sent" do
    account = connect!
    target = run_until_done(post!(account, "No budget"), budget: nil)
    assert target.blocked_by_budget_exhausted?

    target = run_until_done(post!(account, "Too expensive https://example.com"), budget: 100_000)
    assert target.blocked_by_budget_exhausted?
    assert_empty @api.posts
    assert_equal 0, ProviderUsage.sum(:reserved_cost_micros)
  end

  test "a lost response is reconciled from the account's recent posts" do
    account = connect!
    @api.drop_next_post = true
    target = run_until_done(post!(account, "Lost in transit"))
    assert target.published?, target.state
    assert_equal 1, @api.posts.size
  end

  test "a server error after posting is reconciled, not posted twice" do
    account = connect!
    @api.drop_next_post = :gateway
    target = run_until_done(post!(account, "Gateway hiccup"))
    assert target.published?, target.state
    assert_equal 1, @api.posts.size
  end

  test "a JPEG over 5 MB is shrunk in proportion to its bytes" do
    media = SignalCraft::SocialPublisher::MediaInput.new(asset_id: "a", content_type: "image/jpeg", byte_size: 8 * 1024 * 1024,
                                                         media_kind: "image", width: 3000, height: 2000)
    spec = SignalcraftX::Addon.new.media_variant(context: nil, media: media)
    # sqrt(5 MiB * 0.9 / 8 MiB) = 0.75
    assert_equal({ "width" => 2250, "height" => 1500, "fit" => "contain", "jpeg_quality" => 85 }, spec[:parameters])
    assert_nil SignalcraftX::Addon.new.media_variant(context: nil, media: media.dup.tap { |m| m.byte_size = 4 * 1024 * 1024 })
  end

  test "video other than MP4 or MOV gets an MP4 copy no larger than 1920 px" do
    webm = SignalCraft::SocialPublisher::MediaInput.new(asset_id: "v", content_type: "video/webm", byte_size: 1000,
                                                        media_kind: "video", width: 3840, height: 2160)
    spec = SignalcraftX::Addon.new.media_variant(context: nil, media: webm)
    assert_equal ["transcode", "mp4", { "width" => 1920, "height" => 1080, "fit" => "contain", "quality" => 23 }],
                 spec.values_at(:operation, :output_format, :parameters)
    assert_nil SignalcraftX::Addon.new.media_variant(context: nil, media: webm.dup.tap { |m| m.content_type = "video/quicktime" })
  end

  test "images use the simple upload with alt text" do
    account = connect!
    image = ready!(Random.bytes(3000), kind: "image", type: "image/png")
    target = run_until_done(post!(account, "Picture", media: [image]))

    assert target.published?, target.attributes.slice("state", "blocked_reason").inspect
    media_id = @api.posts.sole["media_ids"].sole
    assert_equal [stored_bytes(image), "Alt"], @api.media.fetch(media_id).values_at(:bytes, :alt)
  end

  test "real_encoder sends the automatically converted WebM to X as wide MP4" do
    directory = real_encoder_directory
    account = connect!
    original = ready!(File.binread(directory.join("wide.webm")), kind: "video", type: "video/webm")
    target = post!(account, "Original landscape", media: [original])
    run_until_done(target, rounds: 1)

    assert target.reload.retry_wait?, target.state
    request = original.processing_requests.sole
    assert_equal "transcode", request.operation
    variant = run_real_encoder!(request)
    travel_to [target.retry_at, Time.current].max + 1.second
    assert run_until_done(target).published?, target.attributes.slice("state", "blocked_reason").inspect
    bytes = @api.media.fetch(@api.posts.sole["media_ids"].sole).fetch(:bytes)
    assert_equal stored_bytes(variant), bytes
    File.binwrite(directory.join("x-auto.mp4"), bytes)
  end

  test "video is uploaded in resumable chunks and waits for processing" do
    SignalcraftX::Addon.chunk_bytes = 1000
    SignalcraftX::Addon.segments_per_call = 2
    account = connect!
    video = ready!(Random.bytes(4500), kind: "video", type: "video/mp4")
    target = run_until_done(post!(account, "Clip", media: [video]), rounds: 10)

    assert target.published?, target.attributes.slice("state", "blocked_reason").inspect
    item = @api.media.fetch(@api.posts.sole["media_ids"].sole)
    assert_equal [5, stored_bytes(video)], [item[:segments].size, item[:bytes]]
    assert_equal 0, target.publish_attempts.where(state: "failed").count
  end

  test "weighted length: links count 23 and wide characters count 2" do
    assert_equal 23 + 6, SignalcraftX::Text.weighted_length("Hello https://example.com/very/long/path")
    assert_equal 4, SignalcraftX::Text.weighted_length("日本")
  end
  test "metrics are paid reads at 24 hours and 7 days, with link clicks for recent posts" do
    account = connect!
    target = run_until_done(post!(account, "Measured"))
    assert_equal 24.hours, target.metrics_next_poll_at - target.published_at
    metrics = poll_metrics!(target, @http)
    assert_equal [120.0, "impression_count"], metrics["impressions"]
    assert_equal [9.0, "url_link_clicks"], metrics["link_clicks"]
    assert_equal 5_000, PostMetricPoll.sole.cost_micros
    assert_equal 15_000 + 5_000, ProviderUsage.sum(:committed_cost_micros)
    assert_equal 7.days, target.reload.metrics_next_poll_at - target.published_at
    poll_metrics!(target, @http)
    assert_nil target.reload.metrics_next_poll_at, "the schedule ends"
  end
end

#
# ============================================================================
# GLOSSARY: XAddonTest
# ============================================================================
#
# XAddonTest (this file)
#   CLIENT
#   with_x(budget: 25_000_000, &block)
#   connect!
#   run_until_done(target, budget: 25_000_000, rounds: 8)
#   post!(account, text, media: [])
#   ready!(bytes, kind:, type:)
#   test "connects through the operator's app with PKCE and Basic client authentication"
#   test "posts reserve their cost against the month's budget; links cost more"
#   test "without a budget, or over it, X posts are blocked before anything is sent"
#   test "a lost response is reconciled from the account's recent posts"
#   test "a server error after posting is reconciled, not posted twice"
#   test "a JPEG over 5 MB is shrunk in proportion to its bytes"
#   test "video other than MP4 or MOV gets an MP4 copy no larger than 1920 px"
#   test "images use the simple upload with alt text"
#   test "real_encoder sends the automatically converted WebM to X as wide MP4"
#   test "video is uploaded in resumable chunks and waits for processing"
#   test "weighted length: links count 23 and wide characters count 2"
#   test "metrics are paid reads at 24 hours and 7 days, with link clicks for recent posts"

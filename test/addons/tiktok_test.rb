# frozen_string_literal: true

require "test_helper"

# The TikTok addon (design specifications/02-2) end to end against a fake API.
class TiktokAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @api = FakeTiktok.new
    install_addon!("tiktok")
    use_provider_endpoints("tiktok" => { "api" => @api.origin, "authorize" => @api.origin })
    PluginAppRegistration.create!(plugin_id: "tiktok", instance_host: @api.origin, credentials_source: "operator_config",
                                  redirect_uri: "https://localhost/integrations/tiktok/callback")
    @http = loopback_http
    SignalcraftTiktok::Addon.chunk_bytes = 1000
    SignalcraftTiktok::Addon.single_chunk_limit = 500
    sign_in_as users(:bob)
  end

  teardown do
    @api.stop
    SignalcraftTiktok::Addon.chunk_bytes = nil
    SignalcraftTiktok::Addon.single_chunk_limit = nil
  end

  def with_tiktok(audited: false, id_name: "client_id", &block)
    client = { "tiktok" => { id_name => "tt-key", "client_secret" => "tt-secret", "audited" => audited } }.to_json
    with_settings(provider_app_credentials: client) { with_addon_http(@http, &block) }
  end

  def connect!(audited: false, id_name: "client_id")
    with_tiktok(audited: audited, id_name: id_name) do
      post integration_connect_path("tiktok"), params: { workspace_id: workspaces(:studio).id }
      state = URI.decode_www_form(URI(response.location).query).to_h["state"]
      get integration_callback_path("tiktok"), params: { state: state, code: "any" }
    end
    SocialAccount.find_by!(provider_account_id: FakeTiktok::OPEN_ID)
  end

  def video!(size)
    asset = original_asset(Random.bytes(size), chunk: 700)
    asset.update!(state: "ready", content_type: "video/mp4", media_kind: "video", ready_at: Time.current,
                  metadata: { "width" => 1080, "height" => 1920, "duration_seconds" => 12 })
    asset
  end

  def publish!(account, asset, caption: "Dance #fyp", rounds: 6)
    target = new_target(account: account, body: caption)
    target.post.update!(body: caption)
    target.post.update_shared_media!([{ media_asset: asset }], by: users(:bob))
    target.reload.publish_now!(by: users(:bob))
    rounds.times do
      with_tiktok { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked? || target.failed? || target.needs_attention?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
    end
    target.reload
  end

  test "the operator's client ID is sent as TikTok's client key, and the older client_key name still works" do
    %w[client_id client_key].each do |id_name|
      connect!(id_name: id_name)
      assert_equal ["tt-key", "tt-secret"], @api.token_forms.last.values_at("client_key", "client_secret"), id_name
    end
  end

  test "chunking follows TikTok's rules at the boundaries" do
    addon = SignalcraftTiktok::Addon
    assert_equal [499, 1], addon.chunking(499)
    assert_equal [1000, 1], addon.chunking(1999), "the last chunk takes the remainder"
    assert_equal [1000, 2], addon.chunking(2000)
  end

  test "an unaudited app posts privately, uploading every chunk with its range" do
    account = connect!
    refute account.capabilities["audited"]
    asset = video!(2500)
    target = publish!(account, asset)

    assert target.published?, target.attributes.slice("state", "blocked_reason", "attention_reason").inspect
    init = @api.inits.sole
    assert_equal ["Dance #fyp", "SELF_ONLY", false], init["post_info"].values_at("title", "privacy_level", "disable_comment")
    assert_equal({ "source" => "FILE_UPLOAD", "video_size" => 2500, "chunk_size" => 1000, "total_chunk_count" => 2 }, init["source_info"])
    assert_equal [[0, 999], [1000, 2499]], @api.chunks.map { |c| [c[:first], c[:last]] }
    assert_equal stored_bytes(asset), @api.uploaded
    assert_equal "7300000000000000001", target.remote_post_id
  end

  test "an expired upload URL starts a new upload" do
    account = connect!
    @api.expire_next_upload = true
    target = publish!(account, video!(1500))
    assert target.published?, target.state
    assert_equal 2, @api.inits.size
  end

  test "creator settings that forbid the post block it" do
    account = connect!
    @api.privacy_options = %w[PUBLIC_TO_EVERYONE]
    assert publish!(account, video!(800)).blocked_by_validation_failed?

    @api.privacy_options = %w[SELF_ONLY]
    @api.comment_disabled = true
    assert publish!(account, video!(800)).blocked_by_validation_failed?
  end

  def photo!(name, width: 1080, height: 1080, type: "image/jpeg")
    asset = original_asset(Random.bytes(800), name: name)
    asset.update!(state: "ready", content_type: type, media_kind: "image", ready_at: Time.current,
                  metadata: { "width" => width, "height" => height })
    asset
  end

  test "photo posts wait for the owner to confirm the media address is verified (11-10)" do
    account = connect!
    with_settings(public_media_base_url: "https://media.example.org") do
      target = publish!(account, photo!("one.jpg"), rounds: 1)
      assert target.blocked_by_validation_failed?
      assert_match(/verified with TikTok/, target.publish_attempts.last.safe_message)
      assert_empty @api.photo_inits
    end
  end

  test "photo posts send signed URLs by PULL_FROM_URL and are polled until published (11-10)" do
    account = connect!
    WorkspacePlugin.find_or_create_by!(workspace: workspaces(:studio), plugin_id: "tiktok") { |w| w.assign_attributes(enabled: true, settings_schema_version: 1) }
                   .update_settings!({ "photo_domain_verified" => true }, by: users(:alice))
    with_settings(public_media_base_url: "https://media.example.org") do
      target = new_target(account: account, body: "Three photos\nFrom the trip")
      target.post.update!(body: "Three photos\nFrom the trip")
      target.post.update_shared_media!(%w[a.jpg b.jpg c.jpg].map { |n| { media_asset: photo!(n) } }, by: users(:bob))
      target.reload.publish_now!(by: users(:bob))
      6.times do
        with_tiktok { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
        break if target.reload.published? || target.blocked? || target.failed?

        travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
      end

      assert target.published?, target.state
      init = @api.photo_inits.sole
      assert_equal ["PULL_FROM_URL", "PHOTO", "Three photos"],
                   [init.dig("source_info", "source"), init["media_type"], init.dig("post_info", "title")]
      assert_equal 3, init.dig("source_info", "photo_images").size
      assert init.dig("source_info", "photo_images").all? { |url| url.start_with?("https://media.example.org/fetch/") }
      assert_match %r{/photo/}, target.remote_url.to_s
    end
  end

  test "a large photo gets a 1080-pixel JPEG copy first (11-10)" do
    addon = SignalcraftTiktok::Addon.new
    media = SignalCraft::SocialPublisher::MediaInput.new(content_type: "image/png", byte_size: 900, media_kind: "image",
                                                         width: 4000, height: 3000)
    spec = addon.media_variant(context: nil, media: media)
    assert_equal ["resize", "jpg", 1080, 810], [spec[:operation], spec[:output_format], spec[:parameters]["width"], spec[:parameters]["height"]]
  end

  test "video counts are mapped" do
    target = publish!(connect!, video!(800))
    metrics = poll_metrics!(target, @http)
    assert_equal [3000.0, "view_count"], metrics["views"]
    assert_equal [8.0, "share_count"], metrics["shares"]
  end
end

#
# ============================================================================
# GLOSSARY: TiktokAddonTest
# ============================================================================
#
# TiktokAddonTest (this file)
#   with_tiktok(audited: false, &block)
#   connect!(audited: false)
#   video!(size)
#   publish!(account, asset, caption:, rounds:)
#   test "chunking follows TikTok's rules at the boundaries"
#   test "an unaudited app posts privately, uploading every chunk with its range"
#   test "an expired upload URL starts a new upload"
#   test "creator settings that forbid the post block it"
#   photo!(name, width:, height:, type:)
#   test "photo posts wait for the owner to confirm the media address is verified (11-10)"
#   test "photo posts send signed URLs by PULL_FROM_URL and are polled until published (11-10)"
#   test "a large photo gets a 1080-pixel JPEG copy first (11-10)"
#   test "video counts are mapped"

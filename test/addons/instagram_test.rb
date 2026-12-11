# frozen_string_literal: true

require "test_helper"

# The Instagram addon (design specifications/02-1) end to end against a fake
# Graph API: Instagram Login, JPEG variants, containers from signed URLs,
# status polling and media_publish.
class InstagramAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  CLIENT = { "client_id" => "meta-app", "client_secret" => "meta-secret" }.freeze

  setup do
    @api = FakeInstagram.new
    install_addon!("instagram")
    use_provider_endpoints("instagram" => { "api" => @api.origin, "token" => @api.origin, "authorize" => @api.origin })
    PluginAppRegistration.create!(plugin_id: "instagram", instance_host: @api.origin, credentials_source: "operator_config",
                                  redirect_uri: "https://localhost/integrations/instagram/callback")
    @http = loopback_http
    sign_in_as users(:bob)
  end

  teardown { @api.stop }

  def with_ig(origin: "https://media.example.test", &block)
    with_plugin_config("instagram", credentials: CLIENT) do
      with_settings(public_media_base_url: origin) { with_addon_http(@http, &block) }
    end
  end

  def connect!
    with_ig do
      post integration_connect_path("instagram"), params: { workspace_id: workspaces(:studio).id }
      state = URI.decode_www_form(URI(response.location).query).to_h["state"]
      get integration_callback_path("instagram"), params: { state: state, code: "good-code" }
    end
    SocialAccount.find_by!(provider_account_id: FakeInstagram::USER_ID)
  end

  def jpeg!(bytes = Random.bytes(2000), type: "image/jpeg", width: 1080)
    asset = original_asset(bytes)
    asset.update!(state: "ready", content_type: type, media_kind: "image", ready_at: Time.current,
                  metadata: { "width" => width, "height" => 1080 })
    asset
  end

  def publish!(account, assets, caption: "Caption #tag", rounds: 6, **options)
    target = new_target(account: account, body: caption)
    target.post.update!(body: caption)
    target.post.update_shared_media!(assets.map { |asset| { media_asset: asset, alt_text: "Alt" } }, by: users(:bob))
    target.reload.publish_now!(by: users(:bob))
    rounds.times do
      with_ig(**options) { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked? || target.failed? || target.needs_attention?

      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
    end
    target.reload
  end

  test "connects with Instagram Login and a 60-day token" do
    account = connect!
    assert_equal ["Studio", "studio", "business"], [account.display_name, account.handle, account.account_type]
    assert_in_delta 60.days.from_now, account.credentials_expires_at, 120
  end

  test "a JPEG is published from a signed URL after its container finishes" do
    account = connect!
    image = jpeg!
    target = publish!(account, [image])

    assert target.published?, target.attributes.slice("state", "blocked_reason", "attention_reason").inspect
    container = @api.containers.values.sole
    assert_equal ["Caption #tag", "Alt"], container.values_at("caption", "alt_text")
    assert_match %r{\Ahttps://media\.example\.test/fetch/}, container["image_url"]
    get media_fetch_path(container["image_url"].split("/fetch/").last)
    assert_equal stored_bytes(image), response.body.b
    assert_equal ["#{@api.published.sole['id']}", "https://www.instagram.com/p/#{@api.published.sole['id']}/"],
                 [target.remote_post_id, target.remote_url]
  end

  test "several files become a carousel of child containers" do
    account = connect!
    target = publish!(account, [jpeg!, jpeg!, jpeg!])
    assert target.published?
    children, parent = @api.containers.values.partition { |c| c["is_carousel_item"] == "true" }
    assert_equal 3, children.size
    assert_equal ["CAROUSEL", 3], [parent.sole["media_type"], parent.sole["children"].split(",").size]
  end

  test "non-JPEG images wait for a JPEG copy; protected ones are blocked" do
    account = connect!
    png = jpeg!(type: "image/png")
    target = publish!(account, [png], rounds: 1)
    assert target.retry_wait?
    assert_equal ["resize", "jpg"], [ProcessingRequest.sole.operation, ProcessingRequest.sole.output_format]

    protected_png = jpeg!(type: "image/png")
    protected_png.declare_protection!(by: users(:bob))
    assert publish!(account, [protected_png], rounds: 1).blocked_by_protected_media_incompatible?
  end

  test "without a public media origin Instagram is not available" do
    account = connect!
    target = publish!(account, [jpeg!], rounds: 1, origin: nil)
    assert target.blocked_by_fetch_url_unavailable?
    assert_empty @api.containers
  end

  test "the daily publishing limit waits; a failed container fails the post" do
    account = connect!
    @api.quota_usage = 100
    target = publish!(account, [jpeg!], rounds: 1)
    assert target.retry_wait?
    assert_empty @api.containers

    @api.quota_usage = 0
    @api.container_status = "ERROR"
    target = publish!(account, [jpeg!])
    assert target.failed?, target.state
    assert_empty @api.published
  end
  test "insights are mapped, with reel watch time converted from milliseconds" do
    account = connect!
    target = publish!(account, [jpeg!])
    metrics = poll_metrics!(target, @http)
    assert_equal [900.0, "views"], metrics["views"]
    assert_equal [700.0, "reach"], metrics["reach"]
    assert_equal [4.2, "ig_reels_avg_watch_time"], metrics["avg_watch_seconds"]
  end
end

#
# ============================================================================
# GLOSSARY: InstagramAddonTest
# ============================================================================
#
# InstagramAddonTest (this file)
#   CLIENT
#   with_ig(origin:, &block)
#   connect!
#   jpeg!(bytes = Random.bytes(2000)
#   publish!(account, assets, caption:, rounds:, **options)
#   test "connects with Instagram Login and a 60-day token"
#   test "a JPEG is published from a signed URL after its container finishes"
#   test "several files become a carousel of child containers"
#   test "non-JPEG images wait for a JPEG copy; protected ones are blocked"
#   test "without a public media origin Instagram is not available"
#   test "the daily publishing limit waits; a failed container fails the post"
#   test "insights are mapped, with reel watch time converted from milliseconds"

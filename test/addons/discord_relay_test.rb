# frozen_string_literal: true

require "test_helper"

# Discord through the relay protocol (design specifications/02-9 and 10),
# push mode, end to end against a fake relay.
class DiscordRelayAddonTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @relay = FakeRelay.new
    install_addon!("discord_yagpdb")
    @http = loopback_http
    sign_in_as users(:bob)
  end

  teardown { @relay.stop }

  def connect!(token: FakeRelay::TOKEN)
    with_addon_http(@http) do
      post integration_connect_path("discord_yagpdb"), params: { workspace_id: workspaces(:studio).id, instance_host: "relay.local" }
      registration_id = URI.decode_www_form(URI(response.location).query).to_h["registration_id"]
      post integration_credentials_path("discord_yagpdb"), params: {
        workspace_id: workspaces(:studio).id, registration_id: registration_id,
        credentials: { relay_url: @relay.url, destination_id: FakeRelay::DESTINATION, relay_token: token }
      }
    end
    SocialAccount.find_by(provider_account_id: FakeRelay::DESTINATION)
  end

  def publish!(account, text, media: [], rounds: 4)
    target = new_target(account: account, body: text)
    target.post.update!(body: text)
    target.post.update_shared_media!(media.map { |asset| { media_asset: asset, alt_text: "Alt" } }, by: users(:bob)) if media.any?
    target.reload.publish_now!(by: users(:bob))
    rounds.times do
      with_addon_http(@http) { perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run } }
      break if target.reload.published? || target.blocked? || target.failed? || target.needs_attention?

      @relay.send_queued!
      travel_to [target.retry_at, target.next_poll_at, Time.current].compact.max + 1.second
    end
    target.reload
  end

  test "connects a destination with its limits and options, keeping the token encrypted" do
    account = connect!
    assert_equal ["Studio Community · #news", "discord_channel"], [account.display_name, account.account_type]
    assert_equal 4000, account.capabilities.dig("limits", "max_text_chars")
    assert_equal FakeRelay::TOKEN, JSON.parse(account.credentials)["relay_token"]
    refute_includes account.read_attribute_before_type_cast(:credentials).to_s, FakeRelay::TOKEN
  end

  test "a wrong token is refused" do
    assert_nil connect!(token: "wrong")
    assert_match(/did not accept/, flash[:alert])
  end

  test "delivers text with the destination's allowed options and media fetched from Rails" do
    account = connect!
    WorkspacePlugin.find_by(plugin_id: "discord_yagpdb").update_settings!(
      { "mention_role_ids" => "123456789012345678, nonsense", "publish_announcement" => "1" }, by: users(:alice)
    )
    image = original_asset(Random.bytes(3000))
    image.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    target = publish!(account, "Release notes https://example.com", media: [image])

    assert target.published?, target.attributes.slice("state", "blocked_reason").inspect
    delivery = @relay.deliveries.values.sole
    assert_equal({ "mention_role_ids" => ["123456789012345678"], "publish_announcement" => true }, delivery["body"]["options"])
    # The relay fetches each file from its single-delivery URL, without a session.
    item = delivery["media"].sole
    delete session_path
    get URI(item["fetch_url"]).path
    assert_equal [stored_bytes(image), item["sha256"]], [response.body.b, Digest::SHA256.hexdigest(response.body)]
    assert_equal "https://discord.com/channels/1/2/130123450", target.remote_url
    assert RelayDelivery.sole.delivered?
  end

  test "a queued delivery is polled until the relay sends it" do
    account = connect!
    @relay.queue_first = true
    target = publish!(account, "Later")
    assert target.published?, target.state
    assert_includes @relay.calls.map(&:first), "GET"
  end

  test "a destination the relay cannot post to blocks the target" do
    @relay.can_post = false
    account = connect!
    target = publish!(account, "Nope")
    assert target.blocked_by_reauthorization_required?
    assert_empty @relay.deliveries
  end
end

#
# ============================================================================
# GLOSSARY: DiscordRelayAddonTest
# ============================================================================
#
# DiscordRelayAddonTest (this file)
#   connect!(token: FakeRelay::TOKEN)
#   publish!(account, text, media: [], rounds: 4)
#   test "connects a destination with its limits and options, keeping the token encrypted"
#   test "a wrong token is refused"
#   test "delivers text with the destination's allowed options and media fetched from Rails"
#   test "a queued delivery is polled until the relay sends it"
#   test "a destination the relay cannot post to blocks the target"

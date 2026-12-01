# frozen_string_literal: true

require "test_helper"

# Relay pull mode (design specifications/10) with the Telegram addon: the
# bot polls Rails for due deliveries and reports results.
class TelegramPullTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    install_addon!("telegram_bot")
    sign_in_as users(:bob)
    post integration_relay_links_path("telegram_bot"), params: { workspace_id: workspaces(:studio).id }
    @token = css_select("#relay_token").first["value"]
    @auth = { "Authorization" => "Bearer #{@token}", "Content-Type" => "application/json" }
    delete session_path
  end

  def relay(method, path, body = nil)
    # Tests don't long-poll unless they ask to (11-8).
    path = "#{path}?wait=0" if path == "/deliveries"
    send(method, "/integrations/telegram_bot/relay/v1#{path}", params: body&.to_json, headers: @auth)
    response.parsed_body
  end

  def register!(can_post: true)
    relay :put, "/destinations/chat_42", { destination_id: "chat_42", kind: "telegram_chat", display_name: "Announcements",
                                           container_name: "Studio", can_post: can_post,
                                           limits: { max_text_chars: 4096, max_attachments: 10 }, options: %w[silent] }
    SocialAccount.find_by!(provider_account_id: "chat_42")
  end

  def due_target(account, text = "Hello chat")
    target = new_target(account: account, body: text)
    target.post.update!(body: text)
    target.reload.publish_now!(by: users(:bob))
    perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run }
    target.reload
  end

  def reconcile!(target)
    travel_to target.next_poll_at + 1.second
    perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run }
    target.reload
  end

  test "the link token is shown once and stored only as a digest" do
    assert_equal 1, IntegrationToken.count
    refute_includes IntegrationToken.sole.attributes.values.map(&:to_s).join, @token
    relay :get, "/deliveries"
    assert_response :success
    @auth["Authorization"] = "Bearer wrong"
    relay :get, "/deliveries"
    assert_response :unauthorized
  end

  test "a reported destination becomes an account; due deliveries are leased once and results recorded" do
    account = register!
    assert_equal ["Studio · Announcements", "connected"], [account.display_name, account.connection_status]
    target = due_target(account)
    assert target.awaiting_provider?, target.state

    leased = relay(:get, "/deliveries")["deliveries"]
    assert_equal ["Hello chat", "chat_42"], leased.sole.values_at("text", "destination_id")
    assert_empty relay(:get, "/deliveries")["deliveries"], "a leased delivery is not handed out again"

    key = leased.sole["idempotency_key"]
    result = { idempotency_key: key, status: "delivered", delivered_at: Time.current.utc.iso8601, message_ids: ["901"],
               message_url: "https://t.me/c/1/901", error: nil }
    relay :post, "/deliveries/#{key}/result", result
    assert_response :ok
    relay :post, "/deliveries/#{key}/result", result
    assert_response :ok, "repeating an identical result is fine"
    relay :post, "/deliveries/#{key}/result", result.merge(status: "failed")
    assert_response :conflict

    target = reconcile!(target)
    assert target.published?
    assert_equal ["901", "https://t.me/c/1/901"], [target.remote_post_id, target.remote_url]
  end

  test "an expired lease becomes unknown and is never reissued" do
    account = register!
    target = due_target(account)
    key = relay(:get, "/deliveries")["deliveries"].sole["idempotency_key"]
    travel 3.minutes do
      assert_empty relay(:get, "/deliveries")["deliveries"]
      assert RelayDelivery.find_by(idempotency_key: key).unknown?
      relay :post, "/deliveries/#{key}/extend"
      assert_response :conflict
    end
    target = reconcile!(target)
    assert target.needs_attention?
    assert target.attention_publication_unconfirmed?
  end

  test "unknown fields are rejected and other links' deliveries are invisible" do
    relay :put, "/destinations/chat_42", { destination_id: "chat_42", surprise: true }
    assert_response :unprocessable_content
    relay :post, "/deliveries/#{'k' * 32}/result", { status: "delivered" }
    assert_response :not_found
  end

  test "an empty poll waits up to the requested time, and too many waiters are told to retry (11-8)" do
    register!
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_empty relay(:get, "/deliveries?wait=1")["deliveries"]
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :>=, 0.9

    with_settings(relay_long_poll_max: 0) do
      assert_empty relay(:get, "/deliveries?wait=5")["deliveries"]
      assert_equal "5", response.headers["Retry-After"]
    end
  end

  test "a newer wait for the same link ends the earlier one (11-8)" do
    Publishing::RelayPull.enter("link-1", "first")
    Publishing::RelayPull.enter("link-1", "second")
    refute Publishing::RelayPull.current?("link-1", "first")
    assert Publishing::RelayPull.current?("link-1", "second")
  ensure
    Publishing::RelayPull.leave("link-1", "first")
    Publishing::RelayPull.leave("link-1", "second")
  end

end

#
# ============================================================================
# GLOSSARY: TelegramPullTest
# ============================================================================
#
# TelegramPullTest (this file)
#   relay(method, path, body = nil)
#   register!(can_post: true)
#   due_target(account, text = "Hello chat")
#   reconcile!(target)
#   test "the link token is shown once and stored only as a digest"
#   test "a reported destination becomes an account; due deliveries are leased once and results recorded"
#   test "an expired lease becomes unknown and is never reissued"
#   test "unknown fields are rejected and other links' deliveries are invisible"
#   test "an empty poll waits up to the requested time, and too many waiters are told to retry (11-8)"
#   test "a newer wait for the same link ends the earlier one (11-8)"

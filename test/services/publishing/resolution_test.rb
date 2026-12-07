# frozen_string_literal: true

require "test_helper"

# Settling a Publication unconfirmed (design specifications/05, Status
# language; 02, Publishing state and delivery).
class ResolutionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  SP = SignalCraft::SocialPublisher
  NOW = Time.utc(2026, 10, 23, 12, 0)
  Resolution = Publishing::Resolution

  setup do
    travel_to NOW
    use_fake_addon!
  end

  # A post whose send timed out and that the platform could not confirm.
  def unconfirmed_target(body: "Did this post?")
    target = new_target(body: body)
    target.update!(mode: "manual", state: "scheduled", due_at: NOW - 1.minute)
    FakeSocialAddon.publish_behaviour = ->(**) { raise SP::TransientFailure.new("Timed out", delivery_state: "unknown") }
    FakeSocialAddon.reconcile_behaviour = ->(**) { SP::ReconcileResult.new(status: "unknown") }
    attempt = Publishing::Claimer.new(owner: "test-worker", now: NOW).claim(target.id)
    Publishing::Executor.new(attempt.reload, now: NOW).run
    perform_enqueued_jobs { Publishing::Dispatcher.new(now: NOW, owner: "test-worker").run }
    assert target.reload.attention_publication_unconfirmed?
    target
  end

  def publish_calls = FakeSocialAddon.calls.count { |kind, _| kind == :publish }

  test "check status asks the platform again and records a confirmed post" do
    target = unconfirmed_target
    FakeSocialAddon.reconcile_behaviour = ->(**) { SP::ReconcileResult.new(status: "published", remote_post_id: "found") }

    perform_enqueued_jobs { Resolution.check_status!(target, by: users(:alice)) }

    assert target.reload.published?
    assert_equal "found", target.remote_post_id
    assert_equal 1, publish_calls, "asking again never resends"
  end

  test "check status that still can't tell leaves the publication unconfirmed" do
    target = unconfirmed_target
    perform_enqueued_jobs { Resolution.check_status!(target, by: users(:alice)) }

    assert target.reload.attention_publication_unconfirmed?
    assert_nil target.claim_owner
    assert_raises(Resolution::NotUnconfirmed) { Resolution.check_status!(new_target, by: users(:alice)) }
  end

  test "marking it published closes the intent and records the link" do
    target = unconfirmed_target
    Resolution.mark_published!(target, by: users(:alice), remote_url: "https://bsky.app/profile/me/post/abc")

    target.reload
    assert target.published?
    assert_equal "https://bsky.app/profile/me/post/abc", target.remote_url
    assert target.published_at
    assert target.publish_intents.all?(&:state_closed?)
    assert_equal "published", Resolution.latest_attempt(target).state
    assert_raises(Resolution::Invalid) do
      Resolution.mark_published!(unconfirmed_target(body: "A different unconfirmed post"), by: users(:alice), remote_url: "javascript:alert(1)")
    end
  end

  test "not published without publishing again ends as failed and sends nothing" do
    target = unconfirmed_target
    perform_enqueued_jobs { Resolution.mark_not_published!(target, by: users(:alice)) }

    assert target.reload.failed?
    assert_equal "not_published", Resolution.latest_attempt(target).state
    assert_equal 1, publish_calls
  end

  test "publishing again needs the duplicate-risk confirmation and uses a new intent" do
    target = unconfirmed_target
    first_key = target.publish_intents.sole.idempotency_key
    assert_raises(Resolution::Invalid) { Resolution.mark_not_published!(target, by: users(:alice), publish_again: true) }
    assert target.reload.attention_publication_unconfirmed?

    FakeSocialAddon.publish_behaviour = ->(**) { SP::PublishResult.published(remote_post_id: "again") }
    Resolution.mark_not_published!(target, by: users(:alice), publish_again: true, duplicate_risk_accepted: true)
    perform_enqueued_jobs { Publishing::Dispatcher.new(now: NOW, owner: "test-worker").run }

    target.reload
    assert target.published?, target.state
    assert_equal 2, publish_calls
    intent = target.publish_intents.find_by!(kind: "manual_retry")
    refute_equal first_key, intent.idempotency_key
    assert_equal users(:alice).id, intent.created_by
  end
end

#
# ============================================================================
# GLOSSARY: ResolutionTest
# ============================================================================
#
# ResolutionTest (this file)
#   SP
#   NOW
#   Resolution
#   unconfirmed_target        A post whose send timed out and that the platform could not confirm.
#   publish_calls
#   test "check status asks the platform again and records a confirmed post"
#   test "check status that still can't tell leaves the publication unconfirmed"
#   test "marking it published closes the intent and records the link"
#   test "not published without publishing again ends as failed and sends nothing"
#   test "publishing again needs the duplicate-risk confirmation and uses a new intent"

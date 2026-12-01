# frozen_string_literal: true

module ApplicationHelper
  # Visible labels from design specifications/05, Status language. The label
  # for needs_attention and blocked always comes from the stored reason.
  ATTENTION_LABELS = {
    "publication_unconfirmed" => "Publication unconfirmed",
    "schedule_missed" => "Schedule missed",
    "unsupported_checkpoint_version" => "Needs owner review"
  }.freeze
  BLOCKED_LABELS = {
    "plugin_unavailable" => "Plugin unavailable", "plugin_disabled" => "Plugin unavailable",
    "validation_failed" => "Needs changes", "budget_exhausted" => "Budget reached",
    "protected_media_incompatible" => "Protected image not accepted", "media_unavailable" => "Media not ready",
    "fetch_url_unavailable" => "Not available on this server"
  }.freeze
  STATE_TONES = {
    "published" => "success", "needs_attention" => "warn", "blocked" => "warn", "retry_wait" => "warn",
    "failed" => "danger", "cancelled" => "neutral", "draft" => "neutral"
  }.freeze
  MODE_LABELS = { "queue" => "Queue", "manual" => "Fixed time", "now" => "Now" }.freeze

  def target_state_label(target, now: Time.current)
    case target.state
    when "draft" then "Draft"
    when "scheduled"
      late = target.due_at && target.due_at <= now
      return "Publishing shortly" if late && !target.social_account.channel_queue&.paused?

      target.queue? ? "Queued" : "Scheduled"
    when "preparing" then "Preparing media"
    when "publishing" then "Publishing"
    when "awaiting_provider" then "Processing on service"
    when "published" then "Published"
    when "retry_wait" then "Retry scheduled · #{display_time(target.retry_at, target.workspace.default_timezone)}"
    when "blocked" then BLOCKED_LABELS.fetch(target.blocked_reason, "Needs connection")
    when "needs_attention" then ATTENTION_LABELS.fetch(target.attention_reason)
    when "failed" then "Failed"
    when "cancelled" then "Cancelled"
    end
  end

  def state_badge(target)
    tag.span(target_state_label(target), class: ["badge", STATE_TONES[target.state]])
  end

  def mode_label(target)
    MODE_LABELS.fetch(target.mode)
  end

  # [label, mode] pairs for the composer's mode select.
  def mode_options
    MODE_LABELS.map { |mode, label| [label, mode] }
  end

  # "23 Oct, 09:00" (or "9:00 am" for people who chose 12-hour time) with the
  # year added when it is not the current one.
  def display_time(time, zone)
    return "No slot yet" if time.nil?

    local = time.in_time_zone(zone)
    date = local.strftime(local.year == Time.current.in_time_zone(zone).year ? "%-d %b" : "%-d %b %Y")
    "#{date}, #{clock(local)}"
  end

  # A time of day in the person's chosen format (design specifications/11-6).
  def clock(time)
    time.strftime(current_user_time_format == "12h" ? "%-I:%M %P" : "%H:%M")
  end

  def current_user_time_format = Current.session&.user&.time_format || "24h"

  # The person's display timezone, else the workspace's (11-6).
  def display_zone
    Current.session&.user&.timezone.presence || (@workspace || @queue&.workspace)&.default_timezone || "UTC"
  end

  # Tooltip text with the UTC offset (05, Scheduling and timezone interaction).
  def time_with_offset(time, zone)
    return nil if time.nil?

    local = time.in_time_zone(zone)
    "#{local.strftime('%-d %b %Y, %H:%M')} #{local.formatted_offset} (#{zone})"
  end

  def offset_label(seconds)
    sign = seconds.negative? ? "−" : "+"
    hours, rest = seconds.abs.divmod(3600)
    "UTC#{sign}#{hours}#{rest.zero? ? '' : format(':%02d', rest / 60)}"
  end

  def platform_name(account)
    account.plugin.manifest["name"] || account.plugin_id
  end
  # The estimated price of this publication, and the higher price with a
  # link where the addon states one (05, Composer; 02-4, Cost).
  def cost_note(addon, target)
    snapshot = SignalCraft::SocialPublisher::TargetSnapshot.new(text: target.effective_body.to_s, media: [])
    estimate = addon.estimate_cost(context: nil, target: snapshot).to_i
    text = ": about #{number_to_currency(estimate / 1_000_000.0, precision: 3)} for this post"
    text += ", more because it contains a link" if addon.class.const_defined?(:POST_WITH_LINK_COST_MICROS) && estimate == addon.class::POST_WITH_LINK_COST_MICROS
    text
  rescue StandardError
    ""
  end
end

#
# ============================================================================
# GLOSSARY: ApplicationHelper
# ============================================================================
#
# ApplicationHelper (this file)
#   ATTENTION_LABELS          Visible labels from design specifications/05, Status language.
#   BLOCKED_LABELS
#   STATE_TONES
#   MODE_LABELS
#   target_state_label(target, now: Time.current)
#   state_badge(target)
#   mode_label(target)
#   mode_options              [label, mode] pairs for the composer's mode select.
#   display_time(time, zone)  "23 Oct, 09:00" (or "9:00 am" for people who chose 12-hour time) with the year
#                             added when it is not the current one.
#   clock(time)               A time of day in the person's chosen format (design specifications/11-6).
#   current_user_time_format
#   display_zone              The person's display timezone, else the workspace's (11-6).
#   time_with_offset(time, zone)  Tooltip text with the UTC offset (05, Scheduling and timezone interaction).
#   offset_label(seconds)
#   platform_name(account)
#   cost_note(addon, target)  The estimated price of this publication, and the higher price with a link where
#                             the addon states one (05, Composer; 02-4, Cost).

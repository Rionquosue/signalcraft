# frozen_string_literal: true

# Labels for the Queue page (design specifications/05, Queue card anatomy;
# 06, The publishing desk).
module QueueHelper
  # "Friday, 23 October · EDT" in the display timezone.
  def queue_date_heading(time, zone)
    local = time.in_time_zone(zone)
    format = local.year == Time.current.in_time_zone(zone).year ? "%A, %-d %B" : "%A, %-d %B %Y"
    "#{local.strftime(format)} · #{local.strftime('%Z')}"
  end

  # Targets grouped by their local day; targets without a time come last.
  def queue_days(targets, zone)
    timed, untimed = targets.partition(&:due_at)
    days = timed.group_by { |target| target.due_at.in_time_zone(zone).to_date }.sort.map { |_day, list| [list.first.due_at, list] }
    untimed.any? ? days + [[nil, untimed]] : days
  end

  # The first slot occurrence no queued post holds yet, or nil.
  def next_free_slot(queue, targets)
    return nil unless queue

    taken = targets.filter_map { |target| target.queue_entry&.slot_occurrence_at }.to_set
    queue.next_occurrences(count: taken.size + 1).find { |occurrence| !taken.include?(occurrence.at) }
  end

  # "Sat 24 Oct, 09:00"
  def slot_label(time, zone)
    local = time.in_time_zone(zone)
    "#{local.strftime('%a %-d %b')}, #{clock(local)}"
  end

  # The letter shown in an account's avatar.
  def account_initial(account) = account.display_name.to_s.strip[0]&.upcase || "?"

  # "Bluesky · @studio · 2 queued · 1 scheduled"
  def account_summary(account, targets)
    queued, scheduled = targets.partition(&:queue?)
    parts = [platform_name(account)]
    parts << breakable_handle(account.handle) if account.handle.present?
    parts << "#{queued.size} queued" if queued.any?
    parts << "#{scheduled.size} scheduled" if scheduled.any?
    parts << "Nothing scheduled" if targets.empty?
    safe_join(parts, " · ")
  end

  # "@name@server.example" with line-break opportunities after each "@" and
  # ".", so a long handle wraps at its parts instead of mid-word.
  def breakable_handle(handle)
    pieces = "@#{handle.to_s.delete_prefix('@')}".split(/(?<=\.)|(?<=\w@)/)
    safe_join(pieces.flat_map { |piece| [piece, tag.wbr] }[0...-1])
  end

  # "Shared post", plus what this platform's copy changed (the badge says
  # "Edited for {platform}", sheet 05).
  def content_origin(target)
    changed = [("text" if target.body_overridden?), ("media" if target.media_overridden?)].compact
    changed.empty? ? "Shared post" : "Shared post · own #{changed.join(' and ')}"
  end

  # "1 image", "2 videos", "1 image and 1 video", from a target's media items.
  # A small square preview for a queue card (sheet 05, Queue card anatomy):
  # the image, a video's poster frame, or a placeholder while media is not
  # ready or has no still.
  def queue_thumbnail(asset)
    still = if asset.ready? && asset.media_kind == "image" then Media.thumbnail_for(asset) || asset
            elsif asset.ready? && asset.media_kind == "video" then Media.thumbnail_for(asset)
            end
    return tag.span(class: "mini") unless still

    image_tag media_asset_path(still), alt: "", class: "mini", loading: "lazy", decoding: "async"
  end

  def media_summary(media)
    media.map(&:media_asset).group_by { |asset| asset.media_kind || "file" }.map { |kind, list| pluralize(list.size, kind) }.to_sentence
  end

  # The dashboard URL with this view and account filter.
  def queue_path_with(view: @view, accounts: params[:accounts])
    root_path(workspace_id: @workspace.id, view: (view == "list" ? "list" : nil), accounts: Array(accounts).presence)
  end
end

#
# ============================================================================
# GLOSSARY: QueueHelper
# ============================================================================
#
# QueueHelper (this file)
#   queue_date_heading(time, zone)  "Friday, 23 October · EDT" in the display timezone.
#   queue_days(targets, zone)  Targets grouped by their local day; targets without a time come last.
#   next_free_slot(queue, targets)  The first slot occurrence no queued post holds yet, or nil.
#   slot_label(time, zone)    "Sat 24 Oct, 09:00"
#   account_initial(account)  The letter shown in an account's avatar.
#   account_summary(account, targets)  "Bluesky · @studio · 2 queued · 1 scheduled"
#   breakable_handle(handle)  "@name@server.example" with line-break opportunities after each "@" and ".".
#   queue_thumbnail(asset)    A small square preview for a queue card: the image, a video's poster frame, or a
#                             placeholder.
#   content_origin(target)    "Shared post", plus what this platform's copy changed (the badge says "Edited for
#                             {platform}", sheet 05).
#   media_summary(media)      "1 image", "2 videos", "1 image and 1 video", from a target's media items.
#   queue_path_with(view:, accounts:)  The dashboard URL with this view and account filter.

# frozen_string_literal: true

# Per-platform actions on one target: its own content (design
# specifications/05, Editing a queued post for one platform) and its
# schedule, which is a separate action from content edits.
class PostTargetsController < ApplicationController
  include WorkspaceAccess
  include MediaSelection

  before_action :set_target
  SCHEDULE_ACTIONS = %w[publish_now unschedule cancel reschedule reschedule_preview check_status resolve resolve_preview].freeze
  before_action :authorize_target_action

  private def authorize_target_action
    require_workspace_permission!(@target.workspace_id, "compose")
    permission = SCHEDULE_ACTIONS.include?(action_name) ? "publish" : "edit_drafts"
    require_account_permission!(@target.social_account, permission)
    if action_name.in?(%w[update reset_body reset_media approve_repost]) && @target.editable? && !@target.draft?
      require_account_permission!(@target.social_account, "publish")
    end
  end

  rescue_from PostTarget::NotEditable, PostTarget::ScheduleError, Publishing::TargetOptions::Invalid do |error|
    next render(json: { error: error.message }, status: :unprocessable_content) if request.format.json?

    redirect_to target_tab_path, alert: error.message
  end

  rescue_from Publishing::Resolution::NotUnconfirmed do |error|
    redirect_to root_path(workspace_id: @target.workspace_id), alert: error.message
  end

  rescue_from Publishing::Resolution::Invalid do |error|
    redirect_to resolve_post_target_path(@target), alert: error.message
  end

  # Text for this platform only. Submitting the shared text unchanged keeps
  # the field inheriting.
  def update
    changes = {}
    if params.dig(:post_target, :body)
      body = params.dig(:post_target, :body).to_s
      changes[:body] = body if @target.body_overridden? || body != @target.post.body
    end
    unless params.dig(:post_target, :track_links).nil?
      track = params[:post_target][:track_links] == "1"
      changes[:track_links] = track unless track == @target.track_links
    end
    return autosaved(changes) if request.format.json?

    @target.with_lock do
      raise PostTarget::NotEditable, @target unless @target.editable?

      if params.key?(:target_media)
        media = selected_media(@target.workspace, :target_media)
        changes[:media] = media unless media == media_list(@target.effective_media)
      end
      key = Publishing::VideoCrop::KEY
      previous = @target.provider_options.to_h
      options = platform_options(media)
      changes[:provider_options] = options unless options == previous
      @target.edit_for_platform!(by: current_user, **changes) if changes.any?

      options.fetch(key, {}).each do |id, crop|
        next if crop["approved_asset_id"]
        next if crop == previous.dig(key, id) && params[:render_video_crop] != id

        Publishing::VideoCrop.request_preview!(access_policy(@target.workspace_id).media.find(id), crop)
      end
    end
    redirect_to target_tab_path, notice: "Saved for #{@target.social_account.display_name}."
  end

  def approve_repost
    @target.with_lock do
      matches = Publishing::RepostReview.find_matches(@target)
      key = Publishing::RepostReview.approval_key(@target, matches, revision: @target.revision + 1)
      unless matches.any? && params[:review] == Publishing::RepostReview.approval_key(@target, matches)
        raise Publishing::TargetOptions::Invalid, "The earlier publications changed. Review them again."
      end

      options = @target.provider_options.to_h.merge(Publishing::RepostReview::APPROVAL => key)
      @target.edit_for_platform!(by: current_user, provider_options: options)
    end
    redirect_to target_tab_path, notice: "Repost approved for this destination."
  end

  def crop_preview
    item = @target.effective_media.find_by(media_asset_id: params[:asset_id])
    crop = @target.provider_options.to_h.dig(Publishing::VideoCrop::KEY, params[:asset_id])
    return head :not_found unless item && crop

    request = Publishing::VideoCrop.preview(item.media_asset, crop)
    result = Publishing::VideoCrop.ready_preview(request)
    state = result ? "ready" : (request&.active? ? "pending" : "unavailable")
    response.headers["Cache-Control"] = "no-store"
    render json: { state: state, framing: crop.slice("preset", "x", "y"), preview_id: result&.id,
                   url: result && media_asset_path(result) }
  end

  private def platform_options(media)
    key = Publishing::VideoCrop::KEY
    saved = @target.provider_options.to_h
    submitted = params.dig(:post_target, :options)
    options = saved.except(key)
    if submitted
      raise Publishing::TargetOptions::Invalid, "Invalid platform options." unless submitted.respond_to?(:permit)

      plugin = @target.social_account.plugin
      declared = Publishing::TargetOptions.declared(plugin).map { |option| option["key"] }
      unknown = submitted.keys - declared
      raise Publishing::TargetOptions::Invalid, "Unknown option: #{unknown.join(', ')}." if unknown.any?

      options = Publishing::TargetOptions.clean(plugin, submitted.permit(*declared).to_h)
    end
    crops = saved.fetch(key, {}).dup
    if params.key?(:video_crop) || media
      video_ids = if media
                    media.filter_map { |item| item.fetch(:media_asset).id if item.fetch(:media_asset).media_video? }
                  else
                    @target.effective_media.includes(:media_asset).filter_map { |item| item.media_asset_id if item.media_asset.media_video? }
                  end
      crops.slice!(*video_ids)
      submitted_crops = params.fetch(:video_crop, {})
      raise Publishing::TargetOptions::Invalid, "Invalid video crop." unless submitted_crops.respond_to?(:each_pair)

      submitted_crops.each_pair do |id, input|
        next unless video_ids.include?(id)
        raise Publishing::TargetOptions::Invalid, "Invalid video crop." unless input.respond_to?(:values_at)

        crop = Publishing::VideoCrop.clean(input)
        if crop
          asset = access_policy(@target.workspace_id).media.find(id)
          Publishing::VideoCrop.variant(asset, crop)
          existing = crops[id]
          unchanged = existing&.except("approved_asset_id") == crop
          if params[:approve_video_crop] == id
            result = unchanged && Publishing::VideoCrop.ready_preview(Publishing::VideoCrop.preview(asset, crop))
            unless result && result.id == input["preview_id"]
              raise Publishing::TargetOptions::Invalid, "Generate and review the current crop preview before using it."
            end

            crop["approved_asset_id"] = result.id
          elsif unchanged && existing["approved_asset_id"]
            regenerate = params[:render_video_crop] == id && !Publishing::VideoCrop.approved_result(asset, existing)
            crop["approved_asset_id"] = existing["approved_asset_id"] unless regenerate
          end
          crops[id] = crop
        else
          crops.delete(id)
        end
      end
    end
    options[key] = crops if crops.any?
    options
  end

  # Autosave of this platform's text (11-2), with the same version check as
  # the shared text.
  def autosaved(changes)
    version = Integer(params[:lock_version], exception: false)
    if version != @target.lock_version
      return render json: { error: "conflict", body: @target.effective_body, lock_version: @target.lock_version },
                    status: :conflict
    end

    @target.edit_for_platform!(by: current_user, **changes.slice(:body)) if changes.key?(:body)
    render json: { saved_at: Time.current.iso8601, lock_version: @target.reload.lock_version }
  end

  def reset_body
    @target.reset_body_to_shared!(by: current_user)
    redirect_to target_tab_path, notice: "Text follows the shared draft again."
  end

  def reset_media
    @target.reset_media_to_shared!(by: current_user)
    redirect_to target_tab_path, notice: "Media follows the shared draft again."
  end

  def publish_now
    @target.publish_now!(by: current_user)
    DispatchJob.perform_later
    redirect_back_or_to root_path, notice: publish_now_notice
  end

  def unschedule
    @target.unschedule!(by: current_user)
    redirect_back_or_to root_path, notice: "Moved back to drafts."
  end

  def cancel
    @target.cancel!(by: current_user)
    redirect_back_or_to root_path, notice: "Publication cancelled."
  end

  # Publication unconfirmed (05, Status language): ask the platform again.
  def check_status
    Publishing::Resolution.check_status!(@target, by: current_user)
    redirect_back_or_to root_path(workspace_id: @target.workspace_id),
                        notice: "Asking #{helpers.platform_name(@target.social_account)} whether it was published. " \
                                "This takes a moment; refresh to see the answer."
  end

  # Publication unconfirmed: the person says what they found on the platform.
  def resolve_preview
    raise Publishing::Resolution::NotUnconfirmed unless Publishing::Resolution.unconfirmed?(@target)

    @checkable = Publishing::Resolution.checkable?(@target)
    @attempt = Publishing::Resolution.latest_attempt(@target)
  end

  def resolve
    case params[:outcome]
    when "published"
      Publishing::Resolution.mark_published!(@target, by: current_user, remote_url: params[:remote_url])
      redirect_to root_path(workspace_id: @target.workspace_id), notice: "Marked as published. It is now in History."
    when "not_published"
      again = params[:next] == "publish_again"
      Publishing::Resolution.mark_not_published!(@target, by: current_user, publish_again: again,
                                                          duplicate_risk_accepted: params[:duplicate_risk] == "1")
      redirect_to root_path(workspace_id: @target.workspace_id),
                  notice: again ? publish_now_notice : "Marked as not published. It is now in History as Failed."
    else
      raise Publishing::Resolution::Invalid, "Choose whether it was published."
    end
  end

  # "Copy to new draft" for targets that can no longer be edited: its text
  # and media, as a new draft for the same account.
  def copy
    post = Post.transaction do
      copy = Post.create!(workspace_id: @target.workspace_id, body: @target.effective_body, creator: current_user,
                          updater: current_user)
      @target.effective_media.each_with_index do |item, position|
        copy.post_media.create!(workspace_id: copy.workspace_id, media_asset_id: item.media_asset_id,
                                alt_text: item.alt_text, position: position)
      end
      copy.post_targets.create!(workspace_id: @target.workspace_id, social_account: @target.social_account,
                                mode: "queue", state: "draft", provider_options: @target.provider_options,
                                creator: current_user, updater: current_user)
      copy
    end
    redirect_to edit_post_path(post), notice: "Copied to a new draft. The original publication is unchanged."
  end

  # Dragging a card onto another account's column (11-3): never a move. The
  # preview names the account and that platform's problems; confirming adds
  # a copy for that account to the same post, in its queue.
  def copy_to_preview
    @account = copy_destination
    @copy = build_copy(@account)
    @problem = @copy.scheduling_problem
  end

  def copy_to
    account = copy_destination
    copy = PostTarget.transaction do
      target = build_copy(account)
      target.save!
      target.schedule!(by: current_user, mode: "queue")
      target
    end
    redirect_to root_path(workspace_id: copy.workspace_id),
                notice: "Added a copy for #{account.display_name}. The original publication is unchanged."
  end

  # Dragging a calendar entry to another day (11-3), or "Reschedule…": shows
  # the old and new time; confirming makes the target Fixed time.
  def reschedule_preview
    @zone = (current_user.timezone.presence || @target.workspace.default_timezone)
    @new_local = new_local_time
  end

  def reschedule
    zone = (current_user.timezone.presence || @target.workspace.default_timezone)
    local = new_local_time
    return redirect_to(reschedule_post_target_path(@target), alert: "Choose a date and time.") unless local

    wall = Scheduling::WallClock.local(local.year, local.month, local.day, local.hour, local.min)
    @target.schedule!(by: current_user, mode: "manual", local_at: wall, timezone: zone)
    redirect_to calendar_path(workspace_id: @target.workspace_id, date: local.to_date.iso8601),
                notice: "Rescheduled for #{local.strftime('%-d %b, %H:%M')} (Fixed time). Other platforms are unchanged."
  rescue Scheduling::WallClock::Nonexistent, Scheduling::WallClock::Ambiguous => e
    redirect_to reschedule_post_target_path(@target, date: params[:date], time: params[:time]), alert: e.message
  end

  private

  # The requested day, at `time` or the current local time, in the display timezone.
  def new_local_time
    zone = ActiveSupport::TimeZone[(current_user.timezone.presence || @target.workspace.default_timezone)]
    date = begin
      Date.iso8601(params[:date].to_s)
    rescue Date::Error
      nil
    end
    return nil unless date

    current = (@target.due_at || Time.current).in_time_zone(zone)
    hour, minute = params[:time].to_s.match(/\A(\d{1,2}):(\d{2})\z/)&.captures&.map(&:to_i) || [current.hour, current.min]
    zone.local(date.year, date.month, date.day, hour, minute)
  end

  # The requested account, if the member may both edit drafts and publish there.
  def copy_destination
    policy = access_policy(@target.workspace_id)
    policy.accounts("publish").where(id: policy.accounts("edit_drafts").select(:id)).find(params.require(:account_id))
  end

  # A new draft target on the same post for `account`, with this copy's own text.
  def build_copy(account)
    occurrence = (@target.post.post_targets.where(social_account: account).maximum(:occurrence) || 0) + 1
    target = @target.post.post_targets.new(workspace_id: @target.workspace_id, social_account: account,
                                           occurrence: occurrence, mode: "queue", state: "draft", provider_options: {},
                                           creator: current_user, updater: current_user)
    target.body_override = @target.effective_body if @target.body_overridden?
    target
  end

  def set_target
    @target = accessible(PostTarget).find(params[:id])
    access_policy(@target.workspace_id).posts.find(@target.post_id)
  end

  # The composer, opened on this target's tab.
  def target_tab_path
    edit_post_path(@target.post, target: @target.id)
  end

  def publish_now_notice
    if @target.social_account.channel_queue&.paused?
      "#{@target.social_account.display_name} is paused, so this will not publish until the account is resumed."
    else
      "Publishing to #{@target.social_account.display_name} now."
    end
  end
end

#
# ============================================================================
# GLOSSARY: PostTargetsController
# ============================================================================
#
# PostTargetsController (this file)
#   SCHEDULE_ACTIONS          Actions that change the schedule and need publish access.
#   update                    Text for this platform only.
#   approve_repost            Approves publishing again where earlier publications matched (repost review).
#   crop_preview              JSON state of the preview render for a destination's video crop.
#   autosaved(changes)        Autosave of this platform's text (11-2), with the same version check as the shared
#                             text.
#   reset_body
#   reset_media
#   publish_now
#   unschedule
#   cancel
#   check_status              Publication unconfirmed (05, Status language): ask the platform again.
#   resolve_preview           Publication unconfirmed: the person says what they found on the platform.
#   resolve
#   copy                      "Copy to new draft" for targets that can no longer be edited.
#   copy_to_preview           Dragging a card onto another account's column (11-3): never a move.
#   copy_to
#   reschedule_preview        Dragging a calendar entry to another day (11-3), or "Reschedule…": shows the old
#                             and new time; confirming makes the target Fixed time.
#   reschedule
#   (private)
#   authorize_target_action   Needs Write, edit and schedule posts, then edit or publish access to the account.
#   platform_options(media)
#   new_local_time            The requested day, at `time` or the current local time, in the display timezone.
#   copy_destination          The requested account, if the member may both edit drafts and publish there.
#   build_copy(account)       A new draft target on the same post for `account`, with this copy's own text.
#   set_target
#   target_tab_path           The composer, opened on this target's tab.
#   publish_now_notice

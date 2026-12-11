# frozen_string_literal: true

# The composer (design specifications/05, Composer and independent
# publishing times): one shared draft, one target per selected account,
# each with its own mode and time. Per-platform content edits go through
# PostTargetsController.
class PostsController < ApplicationController
  include WorkspaceAccess
  include MediaSelection

  before_action :set_post, only: %i[edit update autosave archive restore]
  before_action :authorize_post_edit, only: %i[update autosave archive restore]

  private def authorize_post_edit
    policy = access_policy(@post.workspace_id)
    raise Forbidden unless policy.allow_edit_post?(@post)
    if params[:commit_action].in?(%w[schedule schedule_ready]) &&
       @post.post_targets.where.not(social_account_id: policy.accounts("publish").select(:id)).exists?
      raise Forbidden
    end
  end
  before_action :refuse_archived, only: %i[update autosave]
  before_action :load_library, only: %i[edit update]

  def new
    @workspace = selected_workspace(params[:workspace_id])
    return redirect_to(root_path, alert: "You're not a member of any workspace yet.") unless @workspace

    policy = access_policy(@workspace.id)
    raise Forbidden if policy.restricted? && !policy.accounts("edit_drafts").exists?
    require_publisher!(@workspace.id)
    @accounts = policy.accounts("edit_drafts").includes(:plugin, :channel_queue).order(:display_name)
    @post = autosaved_draft || @workspace.posts.new
    @media = chosen_media(@workspace)
  end

  def create
    @workspace = selectable_workspaces.find(params.require(:workspace_id))
    policy = access_policy(@workspace.id)
    raise Forbidden if policy.restricted? && !policy.accounts("edit_drafts").exists?
    require_publisher!(@workspace.id)
    return create_autosaved_draft if request.format.json?

    requested = Array(params[:account_ids]).reject(&:blank?).uniq
    accounts = policy.accounts("edit_drafts").where(id: requested)
    raise ActiveRecord::RecordNotFound if policy.restricted? && accounts.count != requested.size
    if accounts.empty?
      redirect_to new_post_path(workspace_id: @workspace.id, media_ids: params[:media_ids], post_id: autosaved_draft&.id),
                  alert: "Choose at least one account."
      return
    end
    media = chosen_media(@workspace)

    @post = Post.transaction do
      post = autosaved_draft || @workspace.posts.create!(body: params.dig(:post, :body).to_s, creator: current_user,
                                                         updater: current_user)
      body = params.dig(:post, :body).to_s
      post.update_shared_body!(body, by: current_user) if body != post.body
      existing = post.post_targets.pluck(:social_account_id)
      accounts.reject { |account| existing.include?(account.id) }.each do |account|
        post.post_targets.create!(workspace: @workspace, social_account: account, mode: "queue", state: "draft",
                                  creator: current_user, updater: current_user)
      end
      post.update_shared_media!(media.map { |asset| { media_asset: asset } }, by: current_user) if media.any?
      post
    end
    AuditEvent.record!(action: "post.created", workspace: @workspace, subject: @post,
                       details: { targets: accounts.size })
    redirect_to edit_post_path(@post), notice: "Draft saved. Choose when each account publishes."
  end

  def edit
    @composer = Composer.new(@post).check!
    @tab = @post.post_targets.find_by(id: params[:target]) || @composer.rows.first&.target
  end

  # Saves the shared text, then applies the footer action to the schedule table.
  def update
    body = params.dig(:post, :body)
    @post.update_shared_body!(body.to_s, by: current_user) if body && body != @post.body
    @post.update_shared_media!(media_params, by: current_user) if params.key?(:media) && media_params != current_media
    @composer = Composer.new(@post.reload, schedule_params)

    case params[:commit_action]
    when "schedule", "schedule_ready"
      return confirm_publish_now if needs_now_confirmation?

      count = @composer.schedule!(by: current_user, only_ready: params[:commit_action] == "schedule_ready")
      if count.zero? && !@composer.all_ready?
        @tab = @composer.rows.first&.target
        flash.now[:alert] = "Fix the highlighted publications, or schedule only the ready ones."
        render :edit, status: :unprocessable_content
      else
        DispatchJob.perform_later if @composer.now_rows.any?
        redirect_to root_path(workspace_id: @post.workspace_id),
                    notice: "#{helpers.pluralize(count, 'publication')} scheduled."
      end
    else
      @composer.save_choices!(by: current_user)
      redirect_to edit_post_path(@post), notice: "Draft saved."
    end
  end

  # Autosave of the shared text (11-2). Answers 409 with the current text
  # when someone else saved since this page's version, so nothing is
  # overwritten silently.
  def autosave
    version = Integer(params[:lock_version], exception: false)
    if version != @post.lock_version
      return render json: { error: "conflict", body: @post.body, lock_version: @post.lock_version }, status: :conflict
    end

    body = params[:body].to_s
    @post.update_shared_body!(body, by: current_user) if body != @post.body
    render json: { saved_at: Time.current.iso8601, lock_version: @post.reload.lock_version }
  end

  # Archive: leaves Drafts; restoring is offered straight away.
  def archive
    @post.archive!(by: current_user)
    flash[:undo] = { "label" => "Undo", "path" => restore_post_path(@post) }
    redirect_to drafts_path(workspace_id: @post.workspace_id), notice: "Post archived."
  rescue Post::NotArchivable => e
    redirect_to edit_post_path(@post), alert: e.message
  end

  def restore
    @post.restore!(by: current_user)
    redirect_to edit_post_path(@post), notice: "Post restored."
  end

  private

  # Mixed immediate and future targets get a confirmation listing which
  # accounts publish now (05, Composer and independent publishing times).
  def needs_now_confirmation?
    @composer.check!
    proceeding = params[:commit_action] == "schedule_ready" || @composer.all_ready?
    proceeding && params[:confirmed_now].blank? && @composer.now_rows.any?
  end

  def confirm_publish_now
    @confirm_now = @composer.now_rows
    @confirm_action = params[:commit_action]
    @tab = @composer.rows.first&.target
    # Turbo only renders a form response that redirects or has an error
    # status; a 200 here would be dropped and the button would do nothing.
    render :edit, status: :unprocessable_content
  end

  # The first autosave on the New post page creates the draft (11-2); the
  # page then saves to it and the form completes it instead of creating another.
  def create_autosaved_draft
    post = @workspace.posts.create!(body: params[:body].to_s, creator: current_user, updater: current_user)
    AuditEvent.record!(action: "post.created", workspace: @workspace, subject: post, details: { targets: 0 })
    render json: { post_id: post.id, lock_version: post.lock_version, autosave_url: autosave_post_path(post),
                   saved_at: Time.current.iso8601 }, status: :created
  end

  # The draft an earlier autosave created, if the form names one.
  def autosaved_draft
    return nil if params[:post_id].blank?

    policy = access_policy(@workspace.id)
    draft = policy.posts.active.find_by(id: params[:post_id], creator: current_user)
    raise WorkspaceAccess::Forbidden if draft && !policy.allow_edit_post?(draft)

    draft
  end

  # Ready originals chosen with "Use in new post" on the Media page (11-4).
  def chosen_media(workspace)
    ids = Array(params[:media_ids]).first(Post::MAX_MEDIA)
    return [] if ids.empty?

    found = access_policy(workspace.id).media.where(id: ids, kind: "original", state: "ready").index_by(&:id)
    ids.filter_map { |id| found[id] }
  end

  def set_post
    @post = accessible(Post).find(params[:id])
  end

  # An archived post is read-only until it is restored.
  def refuse_archived
    return unless @post.archived?

    message = "This post is archived. Restore it to change it."
    respond_to do |format|
      format.json { render json: { error: message }, status: :unprocessable_content }
      format.any { redirect_to edit_post_path(@post), alert: message }
    end
  end

  # Ready originals offered in the media picker.
  def load_library
    @library = access_policy(@post.workspace_id).media.where(kind: "original", state: "ready").order(created_at: :desc).limit(60)
    # Products for "Insert store link" (11-1).
    @store_products = return_store_products
  end

  def return_store_products
    return [] unless access_policy(@post.workspace_id).workspace_allowed?("view_finance")

    StoreProduct.joins(:store_account).includes(:store_account)
                                  .where(workspace_id: @post.workspace_id, store_accounts: { connection_status: "connected" })
                                  .order(:name).limit(200).to_a
  end

  def media_params = @media_params ||= selected_media(@post.workspace)

  def current_media = media_list(@post.post_media)

  def schedule_params
    params.fetch(:schedule, {}).permit!.to_h.transform_values do |row|
      row.slice("mode", "local_at", "timezone", "utc_offset")
    end
  end
end

#
# ============================================================================
# GLOSSARY: PostsController
# ============================================================================
#
# PostsController (this file)
#   new
#   create
#   edit
#   update                    Saves the shared text, then applies the footer action to the schedule table.
#   autosave                  Autosave of the shared text (11-2).
#   archive                   Archive: leaves Drafts; restoring is offered straight away.
#   restore
#   (private)
#   authorize_post_edit
#   needs_now_confirmation?   Mixed immediate and future targets get a confirmation listing which accounts
#                             publish now (05, Composer and independent publishing times).
#   confirm_publish_now
#   create_autosaved_draft    The first autosave on the New post page creates the draft (11-2); the page then
#                             saves to it and the form completes it instead of creating another.
#   autosaved_draft           The draft an earlier autosave created, if the form names one.
#   chosen_media(workspace)   Ready originals chosen with "Use in new post" on the Media page (11-4).
#   set_post
#   refuse_archived           An archived post is read-only until it is restored.
#   load_library              Ready originals offered in the media picker.
#   return_store_products     Products for "Insert store link" (11-1), for members with financial reports.
#   media_params
#   current_media
#   schedule_params

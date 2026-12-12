# frozen_string_literal: true

# Resolves active workspaces and applies the signed-in user's effective
# account and workspace permissions to controller queries.
module WorkspaceAccess
  extend ActiveSupport::Concern

  class Forbidden < StandardError; end
  class PageDenied < StandardError; end

  # Pages in navigation order with the permission each needs; a refused page sends the member to the first allowed one.
  PAGES = [%w[view_queue root], %w[view_calendar calendar], %w[view_drafts drafts], %w[view_media media_assets],
           %w[view_history history], %w[view_insights insights], %w[view_accounts accounts], %w[view_customers customers],
           %w[manage_workspace edit_settings_workspace], %w[manage_access settings_members], %w[manage_plugins settings_plugins],
           %w[manage_link_domains settings_link_domains]].freeze

  included do
    helper_method :access_policy, :selectable_workspaces, :publisher?, :landing_path
    rescue_from PageDenied do
      landing = landing_path(@denied_workspace_id)
      if landing && landing != request.fullpath
        redirect_to landing, alert: "You don't have access to that page in this workspace."
      else
        render "shared/no_access", status: :forbidden
      end
    end
    rescue_from Forbidden do
      if request.format.json?
        render json: { error: "This action requires additional workspace permissions." }, status: :forbidden
      else
        redirect_back_or_to root_path, alert: "Your role in this workspace can't make that change."
      end
    end
  end

  private

  def selectable_workspaces
    current_user.server_admin? ? Workspace.active : current_user.workspaces.active
  end

  def accessible_workspace_ids = selectable_workspaces.select(:id)

  def accessible(scope)
    base = scope.where(workspace_id: accessible_workspace_ids)
    return base if current_user.server_admin?

    policy_scope = { SocialAccount => :accounts, PostTarget => :target_scope, Post => :posts,
                     MediaAsset => :media, ChannelQueue => :accounts }
    model = base.klass
    permission = policy_scope[model]
    return base unless permission

    column = model == ChannelQueue ? :social_account_id : :id
    current_user.memberships.reduce(base.none) do |result, membership|
      allowed = access_policy(membership.workspace_id).public_send(permission).select(:id)
      result.or(base.where(workspace_id: membership.workspace_id, column => allowed))
    end
  end

  def selected_workspace(workspace_id)
    return selectable_workspaces.find_by(id: workspace_id) if workspace_id.present?

    selectable_workspaces.order(:name).first
  end

  def membership_for(workspace_id)
    return Membership.new(role: "owner") if current_user.server_admin?

    @memberships ||= {}
    @memberships[workspace_id] ||= current_user.memberships.find_by!(workspace_id: workspace_id)
  end

  def access_policy(workspace_id)
    @access_policies ||= {}
    @access_policies[workspace_id.to_s] ||= Access::WorkspacePolicy.new(current_user, workspace_id)
  end

  def require_workspace_permission!(workspace_id, permission)
    raise Forbidden unless access_policy(workspace_id).workspace_allowed?(permission)
  end

  # Refuses a page (an area of the interface) the member's permissions don't include.
  def require_page!(workspace_id, permission)
    return if access_policy(workspace_id).workspace_allowed?(permission)

    @denied_workspace_id = workspace_id
    raise PageDenied
  end

  # The first page the member may open in the workspace, or nil.
  def landing_path(workspace_id)
    return unless workspace_id

    policy = access_policy(workspace_id)
    page = PAGES.find { |permission, _| policy.workspace_allowed?(permission) }
    page && public_send("#{page.last}_path", workspace_id: workspace_id)
  end

  def require_account_permission!(account, permission)
    raise Forbidden unless access_policy(account.workspace_id).accounts(permission).exists?(id: account.id)
  end

  # An account's sign-in secrets (manage_secrets): that account's grant to
  # reconnect it, or the all-accounts grant to connect a new one.
  def require_secrets_permission!(workspace_id, account = nil)
    policy = access_policy(workspace_id)
    raise Forbidden unless account ? policy.allow_account_secrets?(account) : policy.allow_new_account_secrets?
  end

  def publisher?(workspace_id)
    policy = access_policy(workspace_id)
    return false unless policy.workspace_allowed?("compose")

    policy.owner? || policy.accounts("edit_drafts").exists? || policy.accounts("publish").exists? ||
      (!policy.restricted? && policy.membership&.editor?)
  end

  def require_publisher!(workspace_id)
    raise Forbidden unless publisher?(workspace_id)
  end
end

#
# ============================================================================
# GLOSSARY: WorkspaceAccess
# ============================================================================
#
# WorkspaceAccess (this file)
#   Forbidden                 An action the member's permissions don't allow.
#   PageDenied                A page the member's permissions don't include; redirects to their landing page.
#   PAGES                     Pages in navigation order with the permission each needs.
#   (private)
#   selectable_workspaces
#   accessible_workspace_ids
#   accessible(scope)         `scope` limited to the signed-in user's active workspaces and, per workspace, to
#                             what their permissions let them see.
#   selected_workspace(workspace_id)  The requested workspace, or the user's first one by name.
#   membership_for(workspace_id)
#   access_policy(workspace_id)  The member's Access::WorkspacePolicy, cached per request.
#   require_workspace_permission!(workspace_id, permission)  Raises Forbidden without an interface permission.
#   require_page!(workspace_id, permission)  Refuses a page the member's permissions don't include.
#   landing_path(workspace_id)  The first page the member may open in the workspace, or nil.
#   require_account_permission!(account, permission)  Raises Forbidden without an account permission.
#   require_secrets_permission!(workspace_id, account)  manage_secrets for that account, or for all accounts
#                             when connecting a new one.
#   publisher?(workspace_id)  Write, edit and schedule posts, plus edit or publish access to an account.
#   require_publisher!(workspace_id)

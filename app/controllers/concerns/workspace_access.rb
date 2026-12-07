# frozen_string_literal: true

# Resolves active workspaces and applies the signed-in user's effective
# account and workspace permissions to controller queries.
module WorkspaceAccess
  extend ActiveSupport::Concern

  class Forbidden < StandardError; end

  included do
    helper_method :access_policy, :selectable_workspaces, :publisher?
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

  def require_account_permission!(account, permission)
    raise Forbidden unless access_policy(account.workspace_id).accounts(permission).exists?(id: account.id)
  end

  def publisher?(workspace_id)
    policy = access_policy(workspace_id)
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
#   (private)
#   accessible_workspace_ids
#   accessible(scope)         `scope` limited to the signed-in user's active workspaces.
#   selected_workspace(workspace_id)  The requested workspace, or the user's first one by name.
#   membership_for(workspace_id)
#   publisher?(workspace_id)
#   require_publisher!(workspace_id)

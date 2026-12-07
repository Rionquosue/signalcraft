# frozen_string_literal: true

module Settings
  # User management lists members and invitations and assigns workspace groups.
  # Workspace owners also manage membership roles and removal.
  class MembersController < ApplicationController
    include WorkspaceAccess

    before_action :set_access_workspace
    before_action -> { raise Forbidden unless access_policy(@workspace.id).owner? }, only: %i[update destroy]

    def index
      @memberships = @workspace.memberships.includes(:user, :access_groups).order(:created_at)
      @invitations = Invitation.pending.where(workspace: @workspace).order(:created_at)
      @invite_link = flash[:invite_link]
      @policy = access_policy(@workspace.id)
      @invitations = @invitations.where.not(role: "owner") unless @policy.owner?
      @groups = @workspace.access_groups.order(:name).select { |group| @policy.can_delegate?(group) }
    end

    def update
      membership = @workspace.memberships.find(params[:id])
      raise Forbidden if membership.user.server_admin?

      if membership.update(role: params.require(:role))
        AuditEvent.record!(action: "member.role_changed", workspace: @workspace, subject: membership,
                           details: { role: membership.role })
        redirect_to settings_members_path(workspace_id: @workspace.id), notice: "#{membership.user.display_name} is now #{membership.role}."
      else
        redirect_to settings_members_path(workspace_id: @workspace.id), alert: "A workspace needs at least one owner."
      end
    end

    def groups
      policy = access_policy(@workspace.id)
      member = @workspace.memberships.find(params[:id])
      groups = @workspace.access_groups.where(id: Array(params[:group_ids]).reject(&:blank?)).to_a
      member.with_lock do
        unless !member.owner? && !member.user.server_admin? &&
               (policy.owner? || member.group_managed?) &&
               (groups + member.access_groups.to_a).all? { |group| policy.can_delegate?(group) }
          raise Forbidden
        end

        member.access_group_assignments.delete_all
        groups.each { |group| member.access_group_assignments.create!(workspace: @workspace, access_group: group) }
        member.update!(group_managed: true)
        AuditEvent.record!(action: "member.groups_changed", actor: current_user, workspace: @workspace,
                           subject: member, details: { group_ids: groups.map(&:id) })
      end
      redirect_to settings_members_path(workspace_id: @workspace.id), notice: "Groups saved."
    end

    private def set_access_workspace
      @workspace = selected_workspace(params[:workspace_id])
      raise ActiveRecord::RecordNotFound unless @workspace
      require_workspace_permission!(@workspace.id, "manage_access")
    end

    def destroy
      membership = @workspace.memberships.find(params[:id])
      raise Forbidden if membership.user.server_admin?

      if membership.destroy
        AuditEvent.record!(action: "member.removed", workspace: @workspace, details: { user_id: membership.user_id })
        redirect_to settings_members_path(workspace_id: @workspace.id), notice: "#{membership.user.display_name} no longer has access."
      else
        redirect_to settings_members_path(workspace_id: @workspace.id), alert: "A workspace needs at least one owner."
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Settings::MembersController
# ============================================================================
#
# Settings::MembersController (this file)
#   index
#   update
#   destroy

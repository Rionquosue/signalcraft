# frozen_string_literal: true

module Settings
  # Settings → Members (design specifications/11-6): members and their roles,
  # pending invitations, and new invitations. Owners only. A workspace always
  # keeps at least one owner (enforced by Membership).
  class MembersController < ApplicationController
    include OwnerSettings

    def index
      @memberships = @workspace.memberships.includes(:user).order(:created_at)
      @invitations = Invitation.pending.where(workspace: @workspace).order(:created_at)
      @invite_link = flash[:invite_link]
    end

    def update
      membership = @workspace.memberships.find(params[:id])
      if membership.update(role: params.require(:role))
        AuditEvent.record!(action: "member.role_changed", workspace: @workspace, subject: membership,
                           details: { role: membership.role })
        redirect_to settings_members_path(workspace_id: @workspace.id), notice: "#{membership.user.display_name} is now #{membership.role}."
      else
        redirect_to settings_members_path(workspace_id: @workspace.id), alert: "A workspace needs at least one owner."
      end
    end

    def destroy
      membership = @workspace.memberships.find(params[:id])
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

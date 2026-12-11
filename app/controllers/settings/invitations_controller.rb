# frozen_string_literal: true

module Settings
  # Invitations (design specifications/11-6). SignalCraft sends no e-mail in
  # v1: the link is shown once for the owner to send. Only its digest is kept.
  class InvitationsController < ApplicationController
    include WorkspaceAccess
    before_action :set_access_workspace

    private def set_access_workspace
      @workspace = selectable_workspaces.find(params.require(:workspace_id))
      require_workspace_permission!(@workspace.id, "manage_access")
    end

    def create
      email = params.require(:email).to_s
      role = Membership::ROLES.include?(params[:role]) ? params[:role] : "editor"
      raise Forbidden if role == "owner" && !access_policy(@workspace.id).owner?
      if @workspace.memberships.joins(:user).exists?(users: { email: email.strip.downcase })
        return redirect_to settings_members_path(workspace_id: @workspace.id), alert: "#{email} is already a member."
      end

      previous = Invitation.pending.where(workspace: @workspace, email: email.strip.downcase)
      raise Forbidden if previous.where(role: "owner").exists? && !access_policy(@workspace.id).owner?

      previous.update_all(revoked_at: Time.current)
      invitation, token = Invitation.issue!(workspace: @workspace, email: email, role: role, invited_by: current_user)
      AuditEvent.record!(action: "invitation.created", workspace: @workspace, subject: invitation, details: { role: role })
      flash[:invite_link] = invitation_url(token)
      flash[:invite_email] = invitation.email
      redirect_to settings_members_path(workspace_id: @workspace.id)
    rescue ActiveRecord::RecordInvalid => e
      redirect_to settings_members_path(workspace_id: @workspace.id), alert: e.record.errors.full_messages.to_sentence
    end

    def destroy
      invitation = Invitation.pending.where(workspace: @workspace).find(params[:id])
      raise Forbidden if invitation.role == "owner" && !access_policy(@workspace.id).owner?

      invitation.update!(revoked_at: Time.current)
      AuditEvent.record!(action: "invitation.revoked", workspace: @workspace, subject: invitation)
      redirect_to settings_members_path(workspace_id: @workspace.id), notice: "The invitation for #{invitation.email} no longer works."
    end
  end
end

#
# ============================================================================
# GLOSSARY: Settings::InvitationsController
# ============================================================================
#
# Settings::InvitationsController (this file)
#   create
#   destroy
#   (private)
#   set_access_workspace

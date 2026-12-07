# frozen_string_literal: true

# Accepting an invitation (design specifications/11-6). Signed in with the
# invited address: join. Signed in as someone else: told so. Not signed in:
# sign in first when an account exists, or create one with that address.
# Tokens are single use, stored as digests and expire after 7 days.
class InvitationsController < ApplicationController
  allow_unauthenticated_access
  before_action :set_invitation

  def show
    @user = resume_session&.user
    @existing = User.exists?(email: @invitation.email) unless @user
  end

  def create
    user = resume_session&.user
    if user.nil?
      return redirect_to(new_session_path, alert: "Sign in to accept the invitation.") if User.exists?(email: @invitation.email)

      user = User.new(email: @invitation.email, display_name: params[:display_name].to_s.strip,
                      password: params[:password].to_s)
      unless user.save
        flash.now[:alert] = user.errors.full_messages.to_sentence
        @existing = false
        return render :show, status: :unprocessable_content
      end
      start_new_session_for(user)
    end
    return redirect_to(invitation_path(params[:token]), alert: "This invitation is for #{@invitation.email}.") unless user.email == @invitation.email

    accept!(user)
    redirect_to root_path(workspace_id: @invitation.workspace_id), notice: "Welcome to #{@invitation.workspace.name}."
  end

  private

  def set_invitation
    @invitation = Invitation.find_open_by_token(params[:token])
    render :expired, status: :not_found unless @invitation
  end

  def accept!(user)
    Invitation.transaction do
      @invitation.lock!
      raise ActiveRecord::RecordNotFound if @invitation.accepted_at || @invitation.revoked_at

      Membership.find_or_create_by!(workspace_id: @invitation.workspace_id, user: user) do |membership|
        membership.role = @invitation.role
        membership.group_managed = !membership.owner?
      end
      @invitation.update!(accepted_at: Time.current, accepter: user)
    end
    AuditEvent.record!(action: "invitation.accepted", actor: user, workspace: @invitation.workspace, subject: @invitation)
  end
end

#
# ============================================================================
# GLOSSARY: InvitationsController
# ============================================================================
#
# InvitationsController (this file)
#   show
#   create
#   (private)
#   set_invitation
#   accept!(user)

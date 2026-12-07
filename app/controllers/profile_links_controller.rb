# frozen_string_literal: true

# Profile links on the Accounts page (design specifications/11-1): add one
# for a store product or approved site, or remove it.
class ProfileLinksController < ApplicationController
  include WorkspaceAccess

  before_action :set_account

  def create
    link = Links::ProfileLinks.create!(@account, params[:destination_url], by: current_user)
    redirect_to accounts_path(workspace_id: @account.workspace_id, anchor: "profile-links-#{@account.id}"),
                notice: "Profile link ready: #{link.short_url}"
  rescue Links::ProfileLinks::Invalid => e
    redirect_to accounts_path(workspace_id: @account.workspace_id), alert: e.message
  end

  def destroy
    link = Links::ProfileLinks.for_account(@account).find(params[:id])
    Links::ProfileLinks.disable!(link)
    redirect_to accounts_path(workspace_id: @account.workspace_id), notice: "The profile link no longer redirects."
  end

  private

  def set_account
    @account = accessible(SocialAccount).find(params[:account_id])
    require_workspace_permission!(@account.workspace_id, "manage_connections")
  end
end

#
# ============================================================================
# GLOSSARY: ProfileLinksController
# ============================================================================
#
# ProfileLinksController (this file)
#   create
#   destroy
#   (private)
#   set_account

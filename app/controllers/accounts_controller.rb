# frozen_string_literal: true

# The Accounts page (design specifications/05, Plugin-driven UI): connected
# accounts with their status, and Connect for each provider enabled in the
# workspace.
class AccountsController < ApplicationController
  include WorkspaceAccess

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace

    @can_publish = publisher?(@workspace.id)
    @accounts = @workspace.social_accounts.includes(:plugin).order(:display_name)
    @providers = Plugin.where(kind: "social", load_status: "loaded")
                       .where(plugin_id: @workspace.workspace_plugins.enabled.select(:plugin_id)).order(:plugin_id)
  end

  def disconnect
    account = accessible(SocialAccount).find(params[:id])
    require_publisher!(account.workspace_id)
    Accounts::Connection.disconnect!(account, by: current_user)
    redirect_to accounts_path(workspace_id: account.workspace_id),
                notice: "#{account.display_name} was disconnected. Its saved sign-in was deleted."
  end
end

#
# ============================================================================
# GLOSSARY: AccountsController
# ============================================================================
#
# AccountsController (this file)
#   index
#   disconnect

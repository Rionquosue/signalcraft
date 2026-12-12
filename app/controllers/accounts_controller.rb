# frozen_string_literal: true

# The Accounts page (design specifications/05, Plugin-driven UI): connected
# accounts with their status, and Connect for each provider enabled in the
# workspace.
class AccountsController < ApplicationController
  include WorkspaceAccess

  # Connect and Reconnect redirect to the provider's sign-in page, and browsers
  # apply form-action to that redirect. The provider can be any server (a
  # Mastodon instance, a Bluesky PDS), so this page allows any HTTPS origin.
  content_security_policy do |policy|
    policy.form_action :self, :https
  end

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace

    require_page!(@workspace.id, "view_accounts")
    policy = access_policy(@workspace.id)
    @can_publish = policy.workspace_allowed?("manage_connections")
    # manage_secrets: Connect for new accounts, Reconnect per account.
    @can_connect = policy.allow_new_account_secrets?
    @reconnectable = policy.accounts("manage_secrets").pluck(:id).to_set if @can_publish
    @can_manage_stores = policy.workspace_allowed?("manage_stores")
    @finance = policy.workspace_allowed?("view_finance")
    @accounts = policy.accounts.includes(:plugin).order(:display_name)
    @providers = @can_publish ? Plugin.where(kind: "social", load_status: "loaded")
                                     .where(plugin_id: @workspace.workspace_plugins.enabled.select(:plugin_id)).order(:plugin_id) : Plugin.none
    @store_products = @can_manage_stores && @finance ? store_products(@workspace) : []
  end

  def disconnect
    account = accessible(SocialAccount).find(params[:id])
    require_workspace_permission!(account.workspace_id, "manage_connections")
    Accounts::Connection.disconnect!(account, by: current_user)
    redirect_to accounts_path(workspace_id: account.workspace_id),
                notice: "#{account.display_name} was disconnected. Its saved sign-in was deleted."
  end

  private

  # Connected stores' products, offered as profile-link destinations (11-1).
  def store_products(workspace)
    StoreProduct.joins(:store_account).where(workspace_id: workspace.id, store_accounts: { connection_status: "connected" })
                .order(:name).limit(200)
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
#   (private)
#   store_products(workspace)  Connected stores' products, offered as profile-link destinations (11-1).

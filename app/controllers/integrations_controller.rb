# frozen_string_literal: true

# Connecting accounts through an addon (design specifications/04, OAuth,
# webhooks and lifecycle). OAuth callbacks arrive at
# /integrations/{plugin_id}/callback; app-password and API-key addons use a
# declarative credential form instead.
class IntegrationsController < ApplicationController
  include WorkspaceAccess

  allow_unauthenticated_access only: :client_metadata
  before_action :set_registration, only: %i[connect new_credentials create_credentials]
  rescue_from Accounts::Connection::Error, SignalCraft::SocialPublisher::Error do |error|
    redirect_to accounts_path(workspace_id: @workspace&.id), alert: error.message.presence || "The account could not be connected."
  end

  def connect
    if params[:handle].present? && oauth_sign_in?(@registration.plugin)
      # A sign-in offered beside the credential form (Bluesky atproto OAuth, 11-9).
      url = Accounts::Connection.start_oauth!(registration: @registration, workspace: @workspace, session: Current.session,
                                              callback_url: @registration.redirect_uri, reauthorize: @reauthorize,
                                              login_hint: params[:handle].to_s.strip, pkce: true)
      redirect_to url, allow_other_host: true
    elsif Accounts::Connection.interactive?(@registration.plugin)
      url = Accounts::Connection.start_oauth!(registration: @registration, workspace: @workspace, session: Current.session,
                                              callback_url: @registration.redirect_uri, reauthorize: @reauthorize)
      redirect_to url, allow_other_host: true
    else
      redirect_to integration_new_credentials_path(params[:plugin_id], workspace_id: @workspace.id,
                                                   registration_id: @registration.id, reauthorize: @reauthorize&.id)
    end
  end

  def callback
    plugin = Plugin.find(params[:plugin_id])
    return redirect_to(accounts_path, alert: "Sign-in was cancelled.") if params[:error].present?

    account = Accounts::Connection.finish_oauth!(params: callback_params, session: Current.session,
                                                 callback_url: plugin.plugin_app_registrations.first&.redirect_uri) do |state|
      @workspace = selectable_workspaces.find(state.workspace_id)
      require_workspace_permission!(@workspace.id, "manage_connections")
      require_account_permission!(state.reauthorize_social_account, "view_social") if state.reauthorize_social_account
      # Checked again here: the grant may have changed while the person was at the provider.
      require_secrets_permission!(@workspace.id, state.reauthorize_social_account)
    end
    redirect_to accounts_path(workspace_id: account.workspace_id), notice: "#{account.display_name} is connected."
  end

  def new_credentials
    @fields = Accounts::Connection.credential_fields(@registration, workspace: @workspace)
  end

  def create_credentials
    account = Accounts::Connection.connect_with_form!(
      registration: @registration, workspace: @workspace, by: current_user, reauthorize: @reauthorize,
      values: params.fetch(:credentials, {}).permit(*credential_keys).to_h
    )
    redirect_to accounts_path(workspace_id: @workspace.id), notice: "#{account.display_name} is connected."
  end

# Relay pull mode (10): issues a link token for a relay that will poll
# Rails, shown once. Its destinations appear as accounts when the relay
# reports them.
def create_relay_link
  @workspace = selectable_workspaces.find(params.require(:workspace_id))
  require_workspace_permission!(@workspace.id, "manage_connections")
  # The link token is a secret for accounts that don't exist yet.
  require_secrets_permission!(@workspace.id)
  @plugin = Plugin.find(params[:plugin_id])
  addon = Publishing::Addons.publisher_for(@plugin)
  unless addon.respond_to?(:pull_mode?) && addon.pull_mode? && @workspace.workspace_plugins.enabled.exists?(plugin_id: @plugin.plugin_id)
    raise Accounts::Connection::Error, "This provider can't be connected in pull mode."
  end

  @token = IntegrationToken.generate_token
  IntegrationToken.create!(plugin_id: @plugin.plugin_id, link_id: SecureRandom.uuid, purpose: "relay_pull",
                           token_digest: IntegrationToken.digest(@token), workspace: @workspace, creator: current_user)
  AuditEvent.record!(action: "relay_link.created", workspace: @workspace, details: { plugin_id: @plugin.plugin_id })
  @endpoint = "#{SignalCraft.settings.public_base_url}/integrations/#{@plugin.plugin_id}/relay/v1"
  response.headers["Cache-Control"] = "no-store"
  render :relay_link
end

  # The OAuth client metadata an addon publishes, such as Bluesky's (11-9).
  # Public and cacheable: providers fetch it to learn about this server.
  def client_metadata
    plugin = Plugin.find_by!(plugin_id: params[:plugin_id])
    addon = Publishing::Addons.publisher_for(plugin)
    return head(:not_found) unless addon.respond_to?(:client_metadata)

    expires_in 1.hour, public: true
    render json: addon.client_metadata(base_url: SignalCraft.settings.public_base_url.to_s.chomp("/"))
  end

  private

  # Whether the addon offers a sign-in beside its form here (11-9).
  def oauth_sign_in?(plugin)
    addon = Publishing::Addons.publisher_for(plugin)
    addon.respond_to?(:oauth_available?) && addon.oauth_available?
  end

  def set_registration
    @workspace = selectable_workspaces.find(params.require(:workspace_id))
    require_workspace_permission!(@workspace.id, "manage_connections")
    unless @workspace.workspace_plugins.enabled.exists?(plugin_id: params[:plugin_id])
      raise Accounts::Connection::Error, "This provider is not enabled in this workspace."
    end

    registrations = PluginAppRegistration.where(plugin_id: params[:plugin_id])
    @registration = if params[:registration_id].present?
                      registrations.find_by(id: params[:registration_id])
                    elsif params[:instance_host].present?
                      registrations.find_by(instance_host: params[:instance_host].to_s.strip.downcase)
                    elsif registrations.one?
                      registrations.first
                    end
    @registration ||= Accounts::Connection.default_registration(Plugin.find(params[:plugin_id]), params[:instance_host])
    raise Accounts::Connection::Error, "This server isn't set up for that provider yet." unless @registration

    @reauthorize = access_policy(@workspace.id).accounts.find(params[:reauthorize]) if params[:reauthorize].present?
    # Signing in, or entering a key or app password, sets the account's secrets.
    require_secrets_permission!(@workspace.id, @reauthorize)
  end

  # Provider callback parameters, passed to the addon as data.
  def callback_params
    request.query_parameters.merge(request.request_parameters).except("plugin_id")
  end

  def credential_keys
    Accounts::Connection.credential_fields(@registration, workspace: @workspace).map(&:key)
  end
end

#
# ============================================================================
# GLOSSARY: IntegrationsController
# ============================================================================
#
# integrations_controller.rb (this file)
#   client_metadata           The OAuth client metadata an addon publishes, such as Bluesky's (11-9).
#   oauth_sign_in?(plugin)    Whether the addon offers a sign-in beside its form here (11-9).
#   set_registration
#   callback_params           Provider callback parameters, passed to the addon as data.
#   credential_keys
#
# IntegrationsController
#   connect
#   callback
#   new_credentials
#   create_credentials
#   create_relay_link         Relay pull mode (10): issues a link token for a relay that will poll Rails, shown
#                             once.

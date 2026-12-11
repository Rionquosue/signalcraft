# frozen_string_literal: true

module Settings
  # Settings → Plugins (design specifications/05, Plugin-driven UI; 04,
  # lifecycle): needs the Plugins permission. Shows each installed addon's version,
  # compatibility and load problems, the accounts and pending publications it
  # affects, enable/disable with impact, and the addon's declarative settings.
  class PluginsController < ApplicationController
    include WorkspaceAccess

    PENDING_STATES = %w[scheduled preparing publishing awaiting_provider retry_wait].freeze

    before_action :set_workspace
    before_action :set_plugin, except: :index
    rescue_from WorkspaceAccess::Forbidden do
      redirect_to root_path, alert: "Your permission groups don't include Plugins."
    end

    def index
      @plugins = Plugin.order(:plugin_id)
      @enablements = @workspace.workspace_plugins.index_by(&:plugin_id)
      @accounts = @workspace.social_accounts.group(:plugin_id).count
      @pending = @workspace.post_targets.where(state: PENDING_STATES).joins(:social_account)
                           .group("social_accounts.plugin_id").count
    end

    def edit
      @enablement = WorkspacePlugin.for(@workspace, @plugin)
      load_deployment_config
    end

    def update
      @enablement = WorkspacePlugin.for(@workspace, @plugin)
      load_deployment_config
      @enablement.save! if @enablement.new_record?
      @enablement.update_settings!(settings_params, by: current_user)
      redirect_to settings_plugins_path(workspace_id: @workspace.id), notice: "#{plugin_name} settings saved."
    rescue WorkspacePlugin::InvalidSettings => e
      flash.now[:alert] = e.errors.join(" ")
      render :edit, status: :unprocessable_content
    end

    def enable
      raise WorkspaceAccess::Forbidden unless @plugin.usable?

      toggle!(true)
      redirect_to settings_plugins_path(workspace_id: @workspace.id), notice: "#{plugin_name} is enabled."
    end

    # Stops new claims; publications already sending are reconciled (04).
    def disable
      toggle!(false)
      redirect_to settings_plugins_path(workspace_id: @workspace.id),
                  notice: "#{plugin_name} is disabled. Its scheduled publications wait until it is enabled again."
    end

    private

    def set_workspace
      @workspace = selected_workspace(params[:workspace_id])
      raise ActiveRecord::RecordNotFound unless @workspace
      require_workspace_permission!(@workspace.id, "manage_plugins")
    end

    def set_plugin
      @plugin = Plugin.find(params[:id])
    end

    def plugin_name = @plugin.manifest["name"] || @plugin.plugin_id

    # The deployment's API settings for the addon (config/plugins/<id>.yml),
    # shown read-only: credentials only as set or not set, never decrypted.
    def load_deployment_config
      @deployment_config = SignalCraft::Plugins::Config.for(@plugin.plugin_id)
    rescue SignalCraft::Plugins::Config::Invalid => e
      @deployment_config_problems = e.errors
    end

    def toggle!(enabled)
      enablement = WorkspacePlugin.for(@workspace, @plugin)
      enablement.update!(enabled: enabled, enabler: (current_user if enabled), enabled_at: (Time.current if enabled),
                         updated_at: Time.current)
      AuditEvent.record!(action: enabled ? "plugin.enabled" : "plugin.disabled", workspace: @workspace,
                         subject: @plugin, details: { plugin_id: @plugin.plugin_id, version: @plugin.version })
    end

    def settings_params
      keys = Array(@plugin.manifest["settings"]).map { |field| field["key"] }
      params.fetch(:settings, {}).permit(*keys).to_h
    end
  end
end

#
# ============================================================================
# GLOSSARY: Settings::PluginsController
# ============================================================================
#
# Settings::PluginsController (this file)
#   PENDING_STATES
#   index
#   edit
#   update
#   enable
#   disable                   Stops new claims; publications already sending are reconciled (04).
#   (private)
#   set_workspace
#   set_plugin
#   plugin_name
#   load_deployment_config    The addon's config/plugins/<id>.yml, read-only; credentials as set or not set.
#   toggle!(enabled)
#   settings_params

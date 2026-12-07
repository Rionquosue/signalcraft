# frozen_string_literal: true

# Accounts → Stores (design specifications/05; 04, Commerce addon contract;
# 09): connecting itch.io and Jinxxy, fee settings, importing on demand.
class StoresController < ApplicationController
  include WorkspaceAccess

  before_action :set_store, only: %i[edit update destroy import codes create_code]
  rescue_from Stores::Connection::Error, SignalCraft::SocialPublisher::Error do |error|
    redirect_to accounts_path(workspace_id: @workspace&.id), alert: error.message
  end

  def new
    @workspace = selectable_workspaces.find(params.require(:workspace_id))
    require_workspace_permission!(@workspace.id, "view_finance")
    require_workspace_permission!(@workspace.id, "manage_connections")
    @plugin = enabled_plugin!
    @fields = Stores::Connection.credential_fields(@plugin)
  end

  def create
    @workspace = selectable_workspaces.find(params.require(:workspace_id))
    require_workspace_permission!(@workspace.id, "view_finance")
    require_workspace_permission!(@workspace.id, "manage_connections")
    @plugin = enabled_plugin!
    keys = Stores::Connection.credential_fields(@plugin).map(&:key)
    store, warning = Stores::Connection.connect!(workspace: @workspace, plugin: @plugin, by: current_user,
                                                 values: params.fetch(:credentials, {}).permit(*keys).to_h)
    StoreImportJob.perform_later
    flash[:alert] = warning if warning
    redirect_to accounts_path(workspace_id: @workspace.id), notice: "#{store.display_name} is connected. Products and orders are importing."
  end

  def edit; end

  def update
    values = params.fetch(:fees, {}).permit(*@store.fee_descriptors.map { |f| f["key"] }).to_h
    fees = @store.fee_descriptors.each_with_object({}) do |field, result|
      raw = values[field["key"]]
      next if raw.blank?

      number = field["type"] == "integer" ? Integer(raw, 10, exception: false) : Float(raw, exception: false)
      raise Stores::Connection::Error, "#{field['label'] || field['key']} must be a number." if number.nil? || number.negative?

      result[field["key"]] = number
    end
    @store.update!(fee_settings: fees)
    redirect_to accounts_path(workspace_id: @store.workspace_id), notice: "Fee settings saved. Estimated fees apply to orders imported from now on."
  end

  def import
    Stores::Importer.new(@store).run
    redirect_to accounts_path(workspace_id: @store.workspace_id), notice: "#{@store.display_name} imported."
  end

  def destroy
    Stores::Connection.disconnect!(@store, by: current_user)
    redirect_to accounts_path(workspace_id: @store.workspace_id), notice: "#{@store.display_name} was disconnected."
  end

# Attribution codes (02-8, Exact attribution): each tied to one social account.
def codes
  accounts = access_policy(@workspace.id).accounts
  @codes = @store.attribution_codes.active.where(social_account_id: accounts.select(:id)).includes(:social_account).order(:created_at)
  @accounts = accounts.order(:display_name)
  @products = @store.store_products.where(active: true).order(:name)
end

def create_code
  addon = Publishing::Addons.commerce_for(@store.plugin)
  raise Stores::Connection::Error, "#{@store.display_platform} can't create codes." unless addon.respond_to?(:create_attribution_code)

  account = access_policy(@workspace.id).accounts.find(params.require(:social_account_id))
  label = params.require(:code).to_s.strip.upcase
  raise Stores::Connection::Error, "Codes use 3 to 32 letters and digits." unless label.match?(/\A[A-Z0-9]{3,32}\z/)

  products = @store.store_products.where(id: Array(params[:product_ids]))
  created = addon.create_attribution_code(context: Stores::Context.new(store_account: @store), product_ids: products.map(&:provider_product_id),
                                          label: label, settings: { "discount_percent" => params[:discount_percent].to_i })
  @store.attribution_codes.create!(workspace: @workspace, social_account: account, provider_code_id: created.provider_code_id,
                                   code: created.code, kind: created.kind, terms_summary: created.terms_summary, created_by: current_user.id)
  redirect_to codes_store_path(@store), notice: "#{created.code} now credits #{account.display_name}."
end

  private

  def set_store
    @store = accessible(StoreAccount).find(params[:id])
    @workspace = @store.workspace
    require_workspace_permission!(@store.workspace_id, "view_finance")
    require_workspace_permission!(@store.workspace_id, "manage_connections")
  end

  def enabled_plugin!
    plugin = Plugin.find_by(plugin_id: params[:plugin_id], kind: "commerce")
    unless plugin && @workspace.workspace_plugins.enabled.exists?(plugin_id: plugin.plugin_id)
      raise Stores::Connection::Error, "This store is not enabled in this workspace."
    end

    plugin
  end
end

#
# ============================================================================
# GLOSSARY: StoresController
# ============================================================================
#
# stores_controller.rb (this file)
#   codes                     Attribution codes (02-8, Exact attribution): each tied to one social account.
#   create_code
#   set_store
#   enabled_plugin!
#
# StoresController
#   new
#   create
#   edit
#   update
#   import
#   destroy

# frozen_string_literal: true

# Accounts → Customers (design specifications/11-12): buyers from the
# workspace's stores, searchable by email, name, username or response.
# Needs the Customers permission; exporting and forgetting need Export and forget customers.
class CustomersController < ApplicationController
  include WorkspaceAccess

  before_action :set_customer, only: %i[show destroy]

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace
    require_page!(@workspace.id, "view_customers")

    @query = params[:q].to_s.strip[0, 100]
    @page = [params[:page].to_i, 1].max
    directory = Customers::Directory.new(@workspace)
    @rows, @more = directory.page(query: @query, page: @page)
    @total = directory.count
    @can_manage_customers = access_policy(@workspace.id).workspace_allowed?("manage_customers")
  end

  def show
    @workspace = @customer.workspace
    @orders = @customer.store_orders.includes(:store_account, store_order_items: :store_product).order(ordered_at: :desc).limit(200)
    @identities = @customer.store_customers.includes(:store_account)
    @can_manage_customers = access_policy(@workspace.id).workspace_allowed?("manage_customers")
  end

  def export
    workspace = selectable_workspaces.find(params.require(:workspace_id))
    require_workspace_permission!(workspace.id, "manage_customers")
    AuditEvent.record!(action: "customers.exported", workspace: workspace, actor: current_user)
    response.headers["Cache-Control"] = "no-store"
    send_data Customers::Export.new(workspace).csv, type: "text/csv; charset=utf-8",
                                                    filename: "customers-#{Date.current.iso8601}.csv"
  end

  def destroy
    require_workspace_permission!(@customer.workspace_id, "manage_customers")
    Customers::Forget.call(@customer, by: current_user)
    redirect_to customers_path(workspace_id: @customer.workspace_id), notice: "The customer was forgotten. Their orders stay, without buyer details."
  end

  private

  def set_customer
    @customer = accessible(Customer).find(params[:id])
    require_page!(@customer.workspace_id, "view_customers")
  end

end

#
# ============================================================================
# GLOSSARY: CustomersController
# ============================================================================
#
# CustomersController (this file)
#   index
#   show
#   export
#   destroy
#   (private)
#   set_customer

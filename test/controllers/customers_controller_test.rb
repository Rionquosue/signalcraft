# frozen_string_literal: true

require "test_helper"

# Accounts → Customers (design specifications/11-12).
class CustomersControllerTest < ActionDispatch::IntegrationTest
  SP = SignalCraft::SocialPublisher

  setup do
    install_addon!("jinxxy")
    @workspace = workspaces(:studio)
    @store = StoreAccount.create!(workspace: @workspace, plugin_id: "jinxxy", provider_store_id: "s1", display_name: "Shop",
                                  credentials: "{}", connection_status: "connected")
    @product = @store.store_products.create!(workspace: @workspace, provider_product_id: "p1", name: "Fox Avatar")
    @fan = order!("o1", email: "fan@example.com", name: "A Fan", username: "afan", answer: "FoxFan#42")
    order!("o2", email: "other@example.com", name: "Someone Else", username: "else", answer: "Else")
  end

  def order!(id, email:, name:, username:, answer:)
    order = SP::Order.new(provider_order_id: id, ordered_at: 1.day.ago, status: "completed", currency: "USD", gross_minor: 2500,
                          fee_minor: 0, refunded_minor: 0, codes: [],
                          items: [SP::OrderItem.new(provider_product_id: "p1", quantity: 1, gross_minor: 2500, license_key: "KEY-#{id}")],
                          customer: SP::Customer.new(provider_customer_id: "u-#{id}", email: email, name: name, username: username),
                          responses: [{ "label" => "Discord username", "answer" => answer }])
    Stores::Importer.new(@store).upsert_order(order)
    @store.store_orders.find_by!(provider_order_id: id).customer
  end

  test "members list, search and open customers" do
    sign_in_as users(:bob)
    get customers_path(workspace_id: @workspace.id)
    assert_response :success
    assert_select ".account-row", 2
    assert_select "a", text: "Export CSV", count: 0

    get customers_path(workspace_id: @workspace.id, q: "foxfan")
    assert_select ".account-row", 1
    assert_select ".account-row", text: /A Fan/

    get customer_path(@fan)
    assert_response :success
    assert_select "dd", text: "FoxFan#42"
    assert_select "code", text: "KEY-o1"
    assert_select "button", text: "Forget customer", count: 0
  end

  test "owners export a CSV that can't run formulas" do
    @fan.update!(name: "=HYPERLINK(\"x\")")
    sign_in_as users(:alice)
    get export_customers_path(workspace_id: @workspace.id)
    assert_response :success
    assert_equal "text/csv; charset=utf-8", response.media_type + "; charset=utf-8"
    assert_includes response.body, %("'=HYPERLINK(""x"")")
    assert_includes response.body, "Discord username: FoxFan#42"
    assert AuditEvent.exists?(action: "customers.exported")
  end

  test "editors can't export or forget" do
    sign_in_as users(:bob)
    get export_customers_path(workspace_id: @workspace.id)
    assert_redirected_to root_path
    delete customer_path(@fan)
    assert Customer.exists?(@fan.id)
  end

  test "forgetting a customer clears their details and keeps the orders" do
    sign_in_as users(:alice)
    delete customer_path(@fan)
    assert_redirected_to customers_path(workspace_id: @workspace.id)
    order = @store.store_orders.find_by!(provider_order_id: "o1")
    assert_equal [nil, nil, nil], [order.customer_id, order.responses, order.store_order_items.sole.license_keys]
    assert_not Customer.exists?(@fan.id)
    assert_equal 0, StoreCustomer.where(provider_customer_id: "u-o1").count
    assert AuditEvent.exists?(action: "customer.forgotten", subject_id: @fan.id)
  end

  test "customers of other workspaces are not found" do
    stranger = Customer.create!(workspace: workspaces(:other), name: "Elsewhere")
    sign_in_as users(:bob)
    get customer_path(stranger)
    assert_response :not_found
  end
end

#
# ============================================================================
# GLOSSARY: CustomersControllerTest
# ============================================================================
#
# CustomersControllerTest (this file)
#   SP
#   order!(id, email:, name:, username:, answer:)
#   test "members list, search and open customers"
#   test "owners export a CSV that can't run formulas"
#   test "editors can't export or forget"
#   test "forgetting a customer clears their details and keeps the orders"
#   test "customers of other workspaces are not found"

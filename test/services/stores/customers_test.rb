# frozen_string_literal: true

require "test_helper"

# Matching buyers to customers (design specifications/11-12).
class Stores::CustomersTest < ActiveSupport::TestCase
  SP = SignalCraft::SocialPublisher

  setup do
    install_addon!("itch_io")
    install_addon!("jinxxy")
    @workspace = workspaces(:studio)
    @itch = store("itch_io")
    @jinxxy = store("jinxxy")
  end

  def store(plugin) = StoreAccount.create!(workspace: @workspace, plugin_id: plugin, provider_store_id: plugin, display_name: plugin,
                                           credentials: "{}", connection_status: "connected")

  def record(store, at: Time.current, responses: [], **buyer)
    Stores::Customers.new(store).record!(SP::Customer.new(**buyer), responses: responses, ordered_at: at)
  end

  test "the same email on two stores is one customer with two store identities" do
    a = record(@jinxxy, provider_customer_id: "u1", email: "Fan@Example.com", username: "afan")
    b = record(@itch, provider_customer_id: "9", email: " fan@example.com ")
    assert_equal a, b
    assert_equal 2, a.store_customers.count
  end

  test "a buyer without an email is matched by store ID, then merged when an email appears" do
    first = record(@jinxxy, provider_customer_id: "u1", name: "A Fan", responses: [{ "label" => "Discord", "answer" => "afan" }])
    assert_nil first.email
    assert_equal first, record(@jinxxy, provider_customer_id: "u1")

    other = record(@itch, provider_customer_id: "9", email: "fan@example.com")
    merged = record(@jinxxy, provider_customer_id: "u1", email: "fan@example.com")
    assert_equal other, merged
    assert_equal ["A Fan", { "Discord" => "afan" }, 2], [merged.reload.name, merged.responses, merged.store_customers.count]
    assert_not Customer.exists?(first.id)
  end

  test "nothing to match on gives no customer" do
    assert_nil record(@jinxxy)
  end
end

#
# ============================================================================
# GLOSSARY: Stores::CustomersTest
# ============================================================================
#
# Stores::CustomersTest (this file)
#   SP
#   store(plugin)
#   record(store, at:, responses:, **buyer)
#   test "the same email on two stores is one customer with two store identities"
#   test "a buyer without an email is matched by store ID, then merged when an email appears"
#   test "nothing to match on gives no customer"

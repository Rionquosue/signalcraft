# frozen_string_literal: true

module Customers
  # Forget customer (design specifications/11-12): deletes the customer and
  # their store identities, and clears the responses and license keys on
  # their orders, in one transaction. The orders stay, without a customer.
  class Forget
    def self.call(customer, by:)
      Customer.transaction do
        orders = StoreOrder.where(customer_id: customer.id)
        StoreOrderItem.where(store_order_id: orders.select(:id)).update_all(license_keys: nil)
        orders.update_all(responses: nil, customer_id: nil)
        customer.destroy!
        AuditEvent.record!(action: "customer.forgotten", workspace: customer.workspace, subject: customer, actor: by)
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Customers::Forget
# ============================================================================
#
# Customers::Forget (this file)
#   self.call(customer, by:)

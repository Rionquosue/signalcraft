# frozen_string_literal: true

module Stores
  # Finds or creates the customer behind an imported order (design
  # specifications/11-12): by email within the workspace, else by the
  # store's customer ID. Keeps the newest name, username and answers, and
  # merges a buyer first seen without an email into the customer with it.
  class Customers
    SP = SignalCraft::SocialPublisher

    def initialize(store)
      @store = store
    end

    # The customer for one order, or nil when the store gave nothing to match on.
    def record!(buyer, responses:, ordered_at:)
      buyer ||= SP::Customer.new
      digest = Customer.digest(buyer.email)
      provider_id = buyer.provider_customer_id.to_s.presence
      identity = provider_id && @store.store_customers.find_by(provider_customer_id: provider_id)
      customer = digest && @store.workspace.customers.find_by(email_digest: digest)
      return nil unless customer || identity || digest || provider_id

      customer = merge(identity.customer, customer) if identity && customer && identity.customer_id != customer.id
      customer ||= identity&.customer || @store.workspace.customers.new
      update_customer(customer, buyer, digest, responses, ordered_at)
      update_identity(identity, customer, provider_id, buyer.username) if provider_id
      customer
    end

    private

    def update_customer(customer, buyer, digest, responses, ordered_at)
      customer.email = buyer.email.to_s.strip if digest
      customer.email_digest = digest if digest
      customer.name = buyer.name if buyer.name.present?
      answers = Array(responses).to_h { |r| [r["label"].to_s, r["answer"].to_s] }.reject { |label, answer| label.empty? || answer.empty? }
      customer.responses = (customer.responses || {}).merge(answers) if answers.any? && newest?(customer, ordered_at)
      customer.first_order_at = [customer.first_order_at, ordered_at].compact.min
      customer.last_order_at = [customer.last_order_at, ordered_at].compact.max
      customer.save!
    end

    def update_identity(identity, customer, provider_id, username)
      identity ||= @store.store_customers.new(provider_customer_id: provider_id, workspace_id: @store.workspace_id)
      identity.customer = customer
      identity.username = username if username.present?
      identity.save!
    end

    # Older orders imported late don't overwrite newer answers.
    def newest?(customer, ordered_at) = customer.last_order_at.nil? || ordered_at.nil? || ordered_at >= customer.last_order_at

    # Moves everything from a customer found by store ID into the one with
    # the same email, then removes the first.
    def merge(from, into)
      StoreCustomer.where(customer_id: from.id).update_all(customer_id: into.id)
      StoreOrder.where(customer_id: from.id).update_all(customer_id: into.id)
      into.name = into.name.presence || from.name
      into.responses = (from.responses || {}).merge(into.responses || {}) if from.responses.present?
      into.first_order_at = [into.first_order_at, from.first_order_at].compact.min
      into.last_order_at = [into.last_order_at, from.last_order_at].compact.max
      from.reload.destroy!
      into
    end
  end
end

#
# ============================================================================
# GLOSSARY: Stores::Customers
# ============================================================================
#
# Stores::Customers (this file)
#   SP
#   initialize(store)
#   record!(buyer, responses:, ordered_at:)  The customer for one order, or nil when the store gave nothing to
#                             match on.
#   (private)
#   update_customer(customer, buyer, digest, responses, ordered_at)
#   update_identity(identity, customer, provider_id, username)
#   newest?(customer, ordered_at)  Older orders imported late don't overwrite newer answers.
#   merge(from, into)         Moves everything from a customer found by store ID into the one with the same email,
#                             then removes the first.

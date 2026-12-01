# frozen_string_literal: true

module Stores
  # Imports a store's products (every 6 hours) and orders (every
  # STORE_POLL_MINUTES) through its commerce addon (design specifications/04,
  # Commerce addon contract; 09, Orders and profit). Orders are deduplicated
  # by (store, provider order ID); re-imports update status and refunds.
  # Fees the store does not report are estimated from the owner's settings
  # and marked as estimated. A failed import keeps the cursor and backs off.
  class Importer
    SP = SignalCraft::SocialPublisher
    PRODUCTS_EVERY = 6.hours
    MAX_PAGES = 50
    BACKOFF = 30.minutes

    def self.due(now: Time.current)
      StoreAccount.where(connection_status: "connected").where("next_import_at IS NULL OR next_import_at <= ?", now)
    end

    def initialize(store, now: Time.current)
      @store = store
      @now = now
      @addon = Publishing::Addons.commerce_for(store.plugin) if store.plugin.usable?
    end

    # Returns the number of orders created or updated.
    def run
      return 0 unless @addon

      import_products if products_due?
      count = import_orders
      @store.update!(last_import_at: @now, next_import_at: @now + SignalCraft.settings.store_poll_minutes.minutes,
                     last_import_error: @problems.presence&.join("; ")&.slice(0, 1000))
      count
    rescue SP::ReauthorizationRequired, SP::AuthenticationExpired => e
      @store.update!(connection_status: "reauthorization_required", last_import_error: e.message.to_s[0, 1000])
      0
    rescue SP::Error, SignalCraft::HttpClient::Error => e
      @store.update!(next_import_at: @now + BACKOFF, last_import_error: "Import delayed: #{e.message}"[0, 1000])
      0
    end

    private

    def products_due?
      last = @store.addon_state["products_imported_at"]
      last.nil? || Time.zone.parse(last) <= @now - PRODUCTS_EVERY
    end

    def import_products
      seen = []
      cursor = nil
      MAX_PAGES.times do
        page = @addon.list_products(context: Context.new(store_account: @store), cursor: cursor)
        Array(page.products).each { |product| seen << upsert_product(product).id }
        break unless (cursor = page.next_cursor)
      end
      @store.store_products.where.not(id: seen).update_all(active: false, updated_at: @now)
      @store.update!(addon_state: @store.addon_state.merge("products_imported_at" => @now.utc.iso8601))
    end

    def upsert_product(product)
      record = @store.store_products.find_or_initialize_by(provider_product_id: product.provider_product_id.to_s)
      record.update!(workspace_id: @store.workspace_id, name: product.name.to_s[0, 500], url: product.url,
                     currency: product.currency, list_price_minor: product.list_price_minor,
                     active: product.active != false, updated_at: @now)
      record
    end

    def import_orders
      @problems = []
      count = 0
      cursor = nil
      since = @store.last_import_at
      MAX_PAGES.times do
        page = @addon.fetch_orders(context: Context.new(store_account: @store), since: since, cursor: cursor)
        Array(page.orders).each { |order| count += 1 if upsert_order(order) }
        Array(page.problems).each { |id, reason| @problems << "#{id}: #{reason}" }
        @store.update!(addon_state: @store.addon_state.merge(page.state || {})) if page.state
        break unless (cursor = page.next_cursor)
      end
      count
    end

    public

    # Creates or updates one order; true when anything changed.
    def upsert_order(order)
      gross = Integer(order.gross_minor)
      refunded = order.refunded_minor.to_i
      status = refunded.zero? ? "completed" : (refunded >= gross ? "refunded" : "partially_refunded")
      fee = order.fee_minor.nil? ? @store.estimated_fee_minor(gross) : order.fee_minor.to_i
      StoreOrder.transaction do
        record = @store.store_orders.find_or_initialize_by(provider_order_id: order.provider_order_id.to_s)
        responses = Array(order.responses).map { |r| { "label" => r["label"].to_s[0, 200], "answer" => r["answer"].to_s[0, 2000] } }
        customer = Stores::Customers.new(@store).record!(order.customer, responses: responses, ordered_at: order.ordered_at)
        attributes = { customer_id: customer&.id || record.customer_id, responses: responses.presence || record.responses, workspace_id: @store.workspace_id, ordered_at: order.ordered_at, status: status,
                       currency: order.currency.to_s.upcase, gross_minor: gross, refunded_minor: [refunded, gross].min,
                       fee_minor: [fee, gross].min, fee_estimated: order.fee_minor.nil?, codes: Array(order.codes).first(10).map(&:to_s) }
        record.assign_attributes(attributes)
        return false if record.persisted? && !record.changed?

        record.updated_at = @now
        record.save!
        record.store_order_items.delete_all
        Array(order.items).group_by { |item| item.provider_product_id.to_s }.each do |provider_id, items|
          product = @store.store_products.find_or_create_by!(provider_product_id: provider_id) do |p|
            p.assign_attributes(workspace_id: @store.workspace_id, name: "Product #{provider_id}", active: false)
          end
          record.store_order_items.create!(store_product: product, quantity: items.sum { |i| i.quantity.to_i.clamp(1, 1_000_000) },
                                           gross_minor: items.sum { |i| i.gross_minor.to_i },
                                           license_keys: items.filter_map { |i| i.license_key.to_s.presence }.presence)
        end
        # Late or changed orders are attributed at once (09, Attribution model).
        Insights::Attribution.new(@store.workspace, now: @now).allocate(record.reload)
        true
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Stores::Importer
# ============================================================================
#
# Stores::Importer (this file)
#   SP
#   PRODUCTS_EVERY
#   MAX_PAGES
#   BACKOFF
#   self.due(now: Time.current)
#   initialize(store, now: Time.current)
#   run                       Returns the number of orders created or updated.
#   (private)
#   products_due?
#   import_products
#   upsert_product(product)
#   import_orders
#   upsert_order(order)       Creates or updates one order; true when anything changed.

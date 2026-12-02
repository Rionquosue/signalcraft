# frozen_string_literal: true

module Customers
  # The Customers page's list (design specifications/11-12): a workspace's
  # customers, newest first, searched by email, name, store username
  # or response. Details are encrypted, so matching happens after
  # decryption, over at most SCAN_LIMIT customers.
  class Directory
    PER_PAGE = 50
    SCAN_LIMIT = 20_000

    Row = Struct.new(:customer, :usernames, :order_count, keyword_init: true)

    def initialize(workspace)
      @workspace = workspace
    end

    # One page of rows and whether another page follows.
    def page(query: nil, page: 1)
      terms = query.to_s.downcase.split.first(5)
      matches = []
      skip = (page - 1) * PER_PAGE
      scope.find_each(batch_size: 500, order: :desc).with_index do |customer, index|
        break if index >= SCAN_LIMIT
        next unless terms.all? { |term| haystack(customer).include?(term) }

        matches << customer
        break if matches.size > skip + PER_PAGE
      end
      rows = rows_for(matches.drop(skip).first(PER_PAGE))
      [rows, matches.size > skip + PER_PAGE]
    end

    # Every customer, for the export.
    def all = rows_for(scope.order(id: :desc).limit(SCAN_LIMIT).to_a)

    def count = @workspace.customers.count

    private

    # Ordered by id: UUIDv7, so newest customers first when descending.
    def scope = @workspace.customers.includes(:store_customers)

    def haystack(customer)
      [customer.email, customer.name, *customer.store_customers.map(&:username), *(customer.responses || {}).values]
        .compact.join("\n").downcase
    end

    def rows_for(customers)
      counts = StoreOrder.where(customer_id: customers.map(&:id)).group(:customer_id).count
      customers.map do |customer|
        Row.new(customer: customer, usernames: customer.store_customers.filter_map(&:username).uniq,
                order_count: counts.fetch(customer.id, 0))
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Customers::Directory
# ============================================================================
#
# Customers::Directory (this file)
#   PER_PAGE
#   SCAN_LIMIT
#   Row (customer, usernames, order_count)
#   initialize(workspace)
#   page(query:, page:)       One page of rows and whether another page follows.
#   all                       Every customer, for the export.
#   count
#   (private)
#   scope                     Ordered by id: UUIDv7, so newest customers first when descending.
#   haystack(customer)
#   rows_for(customers)

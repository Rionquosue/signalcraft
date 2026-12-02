# frozen_string_literal: true

module Customers
  # Export customers (design specifications/11-12): a CSV of email, name,
  # usernames, latest responses, first and last order, and order count.
  # Cells that a spreadsheet would run as a formula are prefixed with '.
  class Export
    HEADER = ["Email", "Name", "Usernames", "Responses", "First order", "Last order", "Orders"].freeze

    def initialize(workspace)
      @workspace = workspace
    end

    def csv
      rows = Directory.new(@workspace).all.map do |row|
        customer = row.customer
        [customer.email, customer.name, row.usernames.join("; "),
         (customer.responses || {}).map { |label, answer| "#{label}: #{answer}" }.join("; "),
         customer.first_order_at&.utc&.iso8601, customer.last_order_at&.utc&.iso8601, row.order_count]
      end
      ([HEADER] + rows).map { |cells| cells.map { |cell| quote(cell) }.join(",") }.join("\r\n") + "\r\n"
    end

    private

    def quote(value)
      text = value.to_s
      text = "'#{text}" if text.match?(/\A[=+\-@\t\r]/)
      text.match?(/[",\r\n]/) ? %("#{text.gsub('"', '""')}") : text
    end
  end
end

#
# ============================================================================
# GLOSSARY: Customers::Export
# ============================================================================
#
# Customers::Export (this file)
#   HEADER
#   initialize(workspace)
#   csv
#   (private)
#   quote(value)

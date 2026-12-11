# frozen_string_literal: true

# A connected storefront (design specifications/04, Commerce addon contract;
# 09). Credentials are encrypted; fee settings follow the addon's settings.
class StoreAccount < ApplicationRecord
  belongs_to :workspace
  belongs_to :plugin
  belongs_to :connector, class_name: "User", foreign_key: :connected_by, optional: true
  has_many :store_products, dependent: :delete_all
  has_many :store_orders, dependent: :delete_all
  has_many :store_customers, dependent: :delete_all
  has_many :attribution_codes, dependent: :delete_all

  string_enum :connection_status, SocialAccount::CONNECTION_STATUSES
  encrypts :credentials

  def display_platform = plugin.manifest["name"] || plugin_id

  def fee_descriptors = Array(plugin.manifest["settings"])

  # Fee settings with the addon's defaults filled in.
  def fees = fee_descriptors.to_h { |field| [field["key"], fee_settings.fetch(field["key"], field["default"])] }

  # Store fees estimated from the owner's settings when the store does not
  # report them (09, Orders and profit): every *_percent of gross plus every
  # *_fixed_minor per order.
  def estimated_fee_minor(gross_minor)
    percent = fees.select { |key, _| key.end_with?("_percent") }.values.sum { |v| v.to_f }
    fixed = fees.select { |key, _| key.end_with?("_fixed_minor") }.values.sum { |v| v.to_i }
    return 0 if gross_minor.zero?

    [(gross_minor * percent / 100.0).round + fixed, gross_minor].min
  end
end

#
# ============================================================================
# GLOSSARY: StoreAccount
# ============================================================================
#
# StoreAccount (this file)
#   Associations              belongs_to :workspace, belongs_to :plugin, belongs_to :connector, has_many
#                             :store_products, has_many :store_orders, has_many :store_customers,
#                             has_many :attribution_codes
#   connection_status (string_enum)
#   display_platform
#   fee_descriptors
#   fees                      Fee settings with the addon's defaults filled in.
#   estimated_fee_minor(gross_minor)  Store fees estimated from the owner's settings when the store does not
#                             report them (09, Orders and profit): every *_percent of gross plus every
#                             *_fixed_minor per order.

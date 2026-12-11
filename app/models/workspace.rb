# frozen_string_literal: true

class Workspace < ApplicationRecord
  has_many :access_groups, dependent: :delete_all
  has_many :memberships, dependent: :destroy
  has_many :users, through: :memberships
  has_many :invitations, dependent: :destroy
  has_many :workspace_plugins, dependent: :destroy
  has_many :social_accounts, dependent: :restrict_with_error
  has_many :posts, dependent: :restrict_with_error
  has_many :post_targets, dependent: :restrict_with_error
  has_many :media_assets, dependent: :restrict_with_error
  has_many :approved_link_domains, dependent: :delete_all
  has_many :store_accounts, dependent: :restrict_with_error
  has_many :customers, dependent: :restrict_with_error

  attribute :media_quota_bytes, default: -> { SignalCraft.settings.workspace_media_quota_bytes }
  attribute :default_timezone, :string, default: -> { SignalCraft.settings.default_timezone }

  validates :name, presence: true, length: { maximum: 100 }
  validates :media_quota_bytes, numericality: { only_integer: true, greater_than: 0 }
  validates :reporting_currency, format: { with: /\A[A-Z]{3}\z/ }
  validates :attribution_window_days, numericality: { in: 1..30 }
  validates_known_time_zone :default_timezone

  scope :active, -> { where(archived_at: nil) }

  after_create { Access::DefaultGroups.install!(self) }

  def owners
    users.merge(Membership.owner)
  end
end

#
# ============================================================================
# GLOSSARY: Workspace
# ============================================================================
#
# Workspace (this file)
#   Associations              has_many :access_groups, has_many :memberships, has_many :users, has_many
#                             :invitations, has_many :workspace_plugins, has_many :social_accounts, has_many :posts,
#                             has_many :post_targets, has_many :media_assets, has_many :approved_link_domains,
#                             has_many :store_accounts, has_many :customers
#   active (scope)
#   after_create              Installs the default permission groups (Access::DefaultGroups).
#   owners

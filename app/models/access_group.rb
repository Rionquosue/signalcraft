# frozen_string_literal: true

class AccessGroup < ApplicationRecord
  belongs_to :workspace
  has_many :access_group_assignments, dependent: :delete_all
  has_many :memberships, through: :access_group_assignments

  validates :name, presence: true, length: { maximum: 80 }, uniqueness: { scope: :workspace_id }
  validate :validate_rules

  private

  def validate_rules
    unless rules.is_a?(Array) && rules.size <= 1000
      errors.add(:rules, "must be a list of at most 1,000 grants")
      return
    end

    account_ids = workspace.social_accounts.pluck(:id)
    rules.each do |rule|
      valid = rule.is_a?(Hash) && %w[allow deny].include?(rule["effect"]) &&
              if Access::WorkspacePolicy::ACCOUNT.key?(rule["permission"])
                rule["account_id"].nil? || account_ids.include?(rule["account_id"])
              else
                Access::WorkspacePolicy::WORKSPACE.key?(rule["permission"]) && rule["account_id"].nil?
              end
      errors.add(:rules, "contain an unknown permission, effect, or workspace account") unless valid
    end
  end
end

# GLOSSARY: AccessGroup
#   Associations    belongs_to :workspace, has_many :access_group_assignments, has_many :memberships
#   validate_rules  Validates the permission registry, scope and effect. Account permissions
#                   without an account apply to every account.

# frozen_string_literal: true

# Manage sign-in secrets (manage_secrets): connecting, reconnecting and
# entering an account's keys now need this account permission besides
# manage_connections. Groups that could already connect accounts keep that,
# through manage_secrets for all accounts. Rules live in access_groups.rules,
# so the schema is unchanged.
class AddManageSecretsPermission < ActiveRecord::Migration[8.1]
  class Group < ActiveRecord::Base
    self.table_name = "access_groups"
  end

  RULE = { "permission" => "manage_secrets", "effect" => "allow", "account_id" => nil }.freeze

  def up
    Group.find_each do |group|
      connects = group.rules.any? do |r|
        r["permission"] == "manage_connections" && r["effect"] == "allow" && r["account_id"].nil?
      end
      present = group.rules.any? { |r| r["permission"] == "manage_secrets" && r["account_id"].nil? }
      group.update_columns(rules: group.rules + [RULE], updated_at: Time.current) if connects && !present
    end
  end

  def down
    Group.find_each do |group|
      kept = group.rules.reject { |r| r["permission"] == "manage_secrets" }
      group.update_columns(rules: kept, updated_at: Time.current) if kept.size != group.rules.size
    end
  end
end

# GLOSSARY: AddManageSecretsPermission
#   up    Grants manage_secrets for all accounts to groups that allow manage_connections.
#   down  Removes every manage_secrets rule.

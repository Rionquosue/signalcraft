# frozen_string_literal: true

# Interface permissions (11-6): every page now needs its own grant. Existing
# groups keep the pages their members could already open, and every workspace
# receives the default groups. Rules live in access_groups.rules, so the schema
# is unchanged; on a fresh database there is nothing to update.
class AddInterfacePermissions < ActiveRecord::Migration[8.1]
  PAGES = %w[view_queue view_calendar view_drafts view_history search view_media view_insights view_accounts].freeze

  class Group < ActiveRecord::Base
    self.table_name = "access_groups"
  end

  def up
    Group.find_each do |group|
      allowed = ->(permission) { group.rules.any? { |r| r["permission"] == permission && r["effect"] == "allow" } }
      added = PAGES.dup
      added += %w[compose upload_media] if allowed.("edit_drafts") || allowed.("publish")
      added << "manage_queues" if allowed.("publish")
      added << "view_customers" if allowed.("view_finance")
      added << "manage_stores" if allowed.("view_finance") && allowed.("manage_connections")
      present = group.rules.filter_map { |r| r["permission"] if r["account_id"].nil? }
      new_rules = (added - present).map { |p| { "permission" => p, "effect" => "allow", "account_id" => nil } }
      group.update_columns(rules: group.rules + new_rules, updated_at: Time.current) if new_rules.any?
    end

    select_values("SELECT id FROM workspaces").each do |workspace_id|
      existing = select_values("SELECT name FROM access_groups WHERE workspace_id = #{quote(workspace_id)}")
      (Access::DefaultGroups::TEMPLATES.keys - existing).each do |name|
        Group.create!(workspace_id: workspace_id, name: name, rules: Access::DefaultGroups.rules_for(name))
      end
    end
  end

  def down
    # Added grants and default groups stay; they are ordinary data the owner may edit.
  end
end

# GLOSSARY: AddInterfacePermissions
#   PAGES  Page permissions every existing group receives.
#   Group  The access_groups table, without the application model's validations.
#   up     Gives existing groups the pages and actions they could already use; installs the default groups.
#   down   Leaves the added grants and groups: they are ordinary data the owner may edit.

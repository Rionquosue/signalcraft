# frozen_string_literal: true

module Settings
  class AccessGroupsController < ApplicationController
    include WorkspaceAccess

    before_action :set_access_workspace

    def create
      save_group(@workspace.access_groups.new)
    end

    def update
      save_group(@workspace.access_groups.find(params[:id]))
    end

    # Copies a group under a new name; the copy opens with its name field ready to rename.
    def copy
      source = @workspace.access_groups.find(params[:id])
      raise Forbidden unless access_policy(@workspace.id).can_delegate?(source)

      group = @workspace.access_groups.create!(name: copy_name(source.name), rules: source.rules)
      AuditEvent.record!(action: "access_group.saved", actor: current_user, workspace: @workspace, subject: group,
                         details: { copied_from: source.id })
      redirect_to settings_members_path(workspace_id: @workspace.id, group: group.id, rename: 1, anchor: "permission-groups"),
                  notice: "Copied #{source.name}. Give the copy a name and save it."
    end

    # Recreates the default groups the workspace no longer has (owners only).
    def defaults
      raise Forbidden unless access_policy(@workspace.id).owner?

      created = Access::DefaultGroups.install!(@workspace)
      created.each do |group|
        AuditEvent.record!(action: "access_group.saved", actor: current_user, workspace: @workspace, subject: group)
      end
      redirect_to settings_members_path(workspace_id: @workspace.id, group: created.first&.id, anchor: "permission-groups"),
                  notice: created.any? ? "Added #{created.map(&:name).to_sentence}." : "All default groups are present."
    end

    def destroy
      group = @workspace.access_groups.find(params[:id])
      raise Forbidden unless access_policy(@workspace.id).can_delegate?(group)

      group.destroy!
      AuditEvent.record!(action: "access_group.removed", actor: current_user, workspace: @workspace,
                         details: { group_id: group.id })
      redirect_to settings_members_path(workspace_id: @workspace.id, anchor: "permission-groups"), notice: "Group removed."
    end

    private

    def set_access_workspace
      @workspace = selectable_workspaces.find(params.require(:workspace_id))
      require_workspace_permission!(@workspace.id, "manage_access")
    end

    def save_group(group)
      policy = access_policy(@workspace.id)
      AccessGroup.transaction do
        group.lock! if group.persisted?
        raise Forbidden unless policy.can_delegate?(group)

        group.assign_attributes(name: params.require(:name).to_s.strip, rules: submitted_rules)
        raise ActiveRecord::RecordInvalid, group unless group.valid?
        raise Forbidden unless policy.can_delegate?(group)

        group.save!
        AuditEvent.record!(action: "access_group.saved", actor: current_user, workspace: @workspace, subject: group)
      end
      redirect_to settings_members_path(workspace_id: @workspace.id, group: group.id, anchor: "permission-groups"), notice: "Group saved."
    rescue ActiveRecord::RecordInvalid => error
      redirect_to settings_members_path(workspace_id: @workspace.id), alert: error.record.errors.full_messages.to_sentence
    end

    # "Allow" stores an allow rule; anything else leaves the permission denied.
    def submitted_rules
      raw = params.fetch(:grants, ActionController::Parameters.new)
      rules = []
      Access::WorkspacePolicy::WORKSPACE.each_key do |permission|
        add_rule(rules, permission, raw.dig("workspace", permission))
      end
      Access::WorkspacePolicy::ACCOUNT.each_key do |permission|
        add_rule(rules, permission, raw.dig("all_accounts", permission))
      end
      @workspace.social_accounts.pluck(:id).each do |account_id|
        Access::WorkspacePolicy::ACCOUNT.each_key do |permission|
          add_rule(rules, permission, raw.dig("accounts", account_id, permission), account_id)
        end
      end
      rules
    end

    def add_rule(rules, permission, effect, account_id = nil)
      return if effect.blank? || effect == "deny"
      raise Forbidden unless effect == "allow"

      rules << { "permission" => permission, "effect" => "allow", "account_id" => account_id }
    end

    def copy_name(name)
      base = "#{name.first(72)} (copy"
      taken = @workspace.access_groups.pluck(:name).to_set
      ["#{base})", *(2..99).map { |n| "#{base} #{n})" }].find { |candidate| !taken.include?(candidate) } ||
        "#{base} #{SecureRandom.hex(3)})"
    end
  end
end

# GLOSSARY: Settings::AccessGroupsController
#   create, update, destroy   Manage groups within the actor's delegation scope.
#   copy                      Copies a group under a free "(copy)" name; the copy opens ready to rename.
#   defaults                  Recreates missing default groups (owners only).
#   (private)
#   set_access_workspace      Needs User management and permission groups.
#   save_group(group)
#   submitted_rules           "Allow" stores an allow rule; anything else leaves the permission denied.
#   add_rule(rules, permission, effect, account_id = nil)
#   copy_name(name)           "<name> (copy)", or "(copy N)" when taken.

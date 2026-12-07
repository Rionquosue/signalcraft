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

    def destroy
      group = @workspace.access_groups.find(params[:id])
      raise Forbidden unless access_policy(@workspace.id).can_delegate?(group)

      group.destroy!
      AuditEvent.record!(action: "access_group.removed", actor: current_user, workspace: @workspace,
                         details: { group_id: group.id })
      redirect_to settings_members_path(workspace_id: @workspace.id), notice: "Group removed."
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
      redirect_to settings_members_path(workspace_id: @workspace.id), notice: "Group saved."
    rescue ActiveRecord::RecordInvalid => error
      redirect_to settings_members_path(workspace_id: @workspace.id), alert: error.record.errors.full_messages.to_sentence
    end

    def submitted_rules
      raw = params.fetch(:grants, ActionController::Parameters.new)
      rules = []
      Access::WorkspacePolicy::WORKSPACE.each_key do |permission|
        add_rule(rules, permission, raw.dig("workspace", permission))
      end
      @workspace.social_accounts.pluck(:id).each do |account_id|
        Access::WorkspacePolicy::ACCOUNT.each_key do |permission|
          add_rule(rules, permission, raw.dig("accounts", account_id, permission), account_id)
        end
      end
      rules
    end

    def add_rule(rules, permission, effect, account_id = nil)
      return if effect.blank?
      raise Forbidden unless %w[allow deny].include?(effect)

      rules << { "permission" => permission, "effect" => effect, "account_id" => account_id }
    end
  end
end

# GLOSSARY: Settings::AccessGroupsController
#   create, update, destroy   Manage groups within the actor's delegation scope.

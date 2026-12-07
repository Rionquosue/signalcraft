# frozen_string_literal: true

module Access
  class WorkspacePolicy
    ACCOUNT = {
      "view_social" => "View social activity", "edit_drafts" => "Edit drafts",
      "publish" => "Schedule and publish", "view_conversions" => "View conversions"
    }.freeze
    WORKSPACE = {
      "view_finance" => "View financial reports", "manage_connections" => "Manage social connections",
      "manage_access" => "Manage access"
    }.freeze

    attr_reader :membership, :workspace_id, :user

    def initialize(user, workspace_id, membership: nil)
      @user = user
      @workspace_id = workspace_id.to_s
      @membership = membership || user.memberships.find_by(workspace_id: workspace_id)
    end

    def owner? = user.server_admin? || membership&.owner?
    def restricted? = !owner? && (membership.nil? || membership.group_managed?)

    def workspace_allowed?(permission)
      return false unless WORKSPACE.key?(permission)
      return true if owner?
      return false unless membership

      if restricted?
        granted?(permission, nil)
      else
        permission == "view_finance" || (permission == "manage_connections" && membership.editor?)
      end
    end

    def accounts(permission = "view_social")
      scope = SocialAccount.where(workspace_id: workspace_id)
      return scope.none unless ACCOUNT.key?(permission)
      return scope if owner?
      return scope.none unless membership

      unless restricted?
        return scope if %w[view_social view_conversions].include?(permission) || membership.editor?

        return scope.none
      end

      ids = rules.filter_map { |rule| rule["account_id"] if rule["permission"] == permission }.uniq
      ids.select! do |id|
        granted?(permission, id) && (permission == "view_social" || permission == "view_conversions" || granted?("view_social", id))
      end
      scope.where(id: ids)
    end

    def target_scope(permission = "view_social")
      PostTarget.where(workspace_id: workspace_id, social_account_id: accounts(permission).select(:id))
    end

    # Shared text and attachments can disclose hidden destinations. To keep
    # those posts private, require all their destinations to be visible.
    def posts
      scope = Post.where(workspace_id: workspace_id)
      return scope unless restricted?

      hidden = PostTarget.where(workspace_id: workspace_id).where.not(social_account_id: accounts.select(:id))
      scope.where.not(id: hidden.select(:post_id)).where(
        "posts.created_by = :user OR posts.id IN (:visible)",
        user: user.id, visible: target_scope.select(:post_id)
      )
    end

    def media
      scope = MediaAsset.where(workspace_id: workspace_id)
      return scope unless restricted?
      return scope.none unless accounts.exists?

      originals = scope.where(kind: "original", uploaded_by: user.id)
      previews = scope.where(source_asset_id: originals.select(:id))
                      .where("variant_key LIKE ? OR variant_key LIKE ?", "thumbnail-%", "crop-%")
      scope.where(id: originals.select(:id)).or(scope.where(id: previews.select(:id)))
    end

    def allow_edit_post?(post)
      return true if owner? || (!restricted? && membership&.editor?)

      targets = post.post_targets
      if targets.exists?
        targets.where.not(social_account_id: accounts("edit_drafts").select(:id)).none? &&
          targets.editable.where.not(state: "draft").where.not(social_account_id: accounts("publish").select(:id)).none?
      else
        post.created_by == user.id && accounts("edit_drafts").exists?
      end
    end

    def allow_manage_queue?(account)
      return false unless accounts("publish").exists?(id: account.id)
      return true unless restricted?

      # Queue-wide changes can move other posts or expose them in previews.
      # Leave a queue containing hidden live targets to its workspace owner.
      !PostTarget.where(social_account: account)
                 .where(state: %w[scheduled retry_wait blocked needs_attention])
                 .where.not(post_id: posts.select(:id)).exists?
    end

    def can_delegate?(group)
      return true if owner?
      return false unless workspace_allowed?("manage_access")

      group.rules.all? do |rule|
        permission = rule.fetch("permission")
        rule["account_id"] ? accounts(permission).exists?(id: rule["account_id"]) : workspace_allowed?(permission)
      end
    end

    private

    def rules
      @rules ||= membership ? membership.access_groups.flat_map(&:rules) : []
    end

    def granted?(permission, account_id)
      matching = rules.select { |rule| rule["permission"] == permission && rule["account_id"] == account_id }
      matching.any? { |rule| rule["effect"] == "allow" } && matching.none? { |rule| rule["effect"] == "deny" }
    end
  end
end

# GLOSSARY: Access::WorkspacePolicy
#   ACCOUNT, WORKSPACE        Registry of account and workspace permissions.
#   accounts(permission)     Account scope after applying deny precedence.
#   target_scope(permission)  Applies a permission to destination rows.
#   posts                     Excludes shared posts with inaccessible destinations.
#   media                     Scopes the personal uploads available to restricted members.
#   can_delegate?(group)      Allows delegation only within the actor's own grants.

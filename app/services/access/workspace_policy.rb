# frozen_string_literal: true

module Access
  class WorkspacePolicy
    # manage_secrets partitions an account's sign-in secrets off from the rest
    # of managing connections: connecting, reconnecting, and entering or
    # replacing its tokens, API keys and app passwords. It needs
    # manage_connections as well.
    ACCOUNT = {
      "view_social" => "View social activity", "edit_drafts" => "Edit drafts",
      "publish" => "Schedule and publish", "view_conversions" => "View conversions",
      "manage_secrets" => "Manage sign-in secrets: connect, reconnect, API keys and app passwords"
    }.freeze

    # One permission per area of the interface, grouped as the group editor shows them.
    FEATURES = {
      "Posts" => {
        "view_queue" => "Queue",
        "manage_queues" => "Edit queue schedules, pause and reorder queues",
        "view_calendar" => "Calendar",
        "view_drafts" => "Drafts",
        "compose" => "Write, edit and schedule posts",
        "view_history" => "History",
        "search" => "Search"
      },
      "Media" => {
        "view_media" => "Media library",
        "upload_media" => "Upload media",
        "manage_media" => "Organise media: folders, protection, retry checks, remove from workspace",
        "manage_library_files" => "Library files: rename, move, Trash and rescan"
      },
      "Insights" => {
        "view_insights" => "Insights: post performance",
        "view_finance" => "Financial reports: sales, revenue, clicks and costs",
        "manage_costs" => "Record monthly costs"
      },
      "Sales" => {
        "view_customers" => "Customers",
        "manage_customers" => "Export and forget customers",
        "manage_stores" => "Connect stores, import orders and create discount codes"
      },
      "Accounts" => {
        "view_accounts" => "Accounts",
        "manage_connections" => "Connect and disconnect social accounts, edit profile links"
      },
      "Settings" => {
        "manage_workspace" => "Workspace settings",
        "manage_access" => "User management and permission groups",
        "manage_plugins" => "Plugins",
        "manage_link_domains" => "Tracked link domains"
      }
    }.freeze
    WORKSPACE = FEATURES.values.reduce(:merge).freeze

    # Members not yet moved to permission groups keep the access their role always had.
    VIEWER = %w[view_queue view_calendar view_drafts view_history search view_media view_insights
                view_finance view_customers view_accounts].freeze
    EDITOR = (VIEWER + %w[manage_queues compose upload_media manage_media manage_connections manage_stores]).freeze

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
      return granted?(permission, nil) if restricted?

      (membership.editor? ? EDITOR : VIEWER).include?(permission)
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

      ids = if granted?(permission, nil)
              scope.pluck(:id)
            else
              rules.filter_map { |rule| rule["account_id"] if rule["permission"] == permission }.uniq
            end
      ids.select! do |id|
        account_granted?(permission, id) &&
          (permission == "view_social" || permission == "view_conversions" || account_granted?("view_social", id))
      end
      scope.where(id: ids)
    end

    # True when a permission covers every account, including ones connected later.
    def all_accounts_allowed?(permission)
      owner? || (restricted? && ACCOUNT.key?(permission) && granted?(permission, nil))
    end

    # Entering or replacing the secrets of an account that is already
    # connected (Reconnect): manage_connections, and manage_secrets for that account.
    def allow_account_secrets?(account)
      workspace_allowed?("manage_connections") && accounts("manage_secrets").exists?(id: account.id)
    end

    # Secrets for an account that doesn't exist yet (Connect, relay pull
    # links). A grant scoped to particular accounts can't cover an account
    # that isn't connected yet, so this needs manage_secrets for all accounts.
    # Members not managed by groups keep what their role allowed.
    def allow_new_account_secrets?
      return false unless workspace_allowed?("manage_connections")
      return true if owner?
      return granted?("manage_secrets", nil) if restricted?

      membership&.editor? || false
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

    # Restricted members see their own uploads, unless a group lets them organise the library.
    def media
      scope = MediaAsset.where(workspace_id: workspace_id)
      return scope unless restricted?
      return scope if workspace_allowed?("manage_media") || workspace_allowed?("manage_library_files")
      return scope.none unless accounts.exists?

      originals = scope.where(kind: "original", uploaded_by: user.id)
      previews = scope.where(source_asset_id: originals.select(:id))
                      .where("variant_key LIKE ? OR variant_key LIKE ?", "thumbnail-%", "crop-%")
      scope.where(id: originals.select(:id)).or(scope.where(id: previews.select(:id)))
    end

    # Media on posts the member may see, with its versions: previews in the queue, calendar and drafts.
    def post_media
      scope = MediaAsset.where(workspace_id: workspace_id)
      return scope unless restricted?

      visible = posts.select(:id)
      shared = PostMedia.where(post_id: visible).select(:media_asset_id)
      own = PostTargetMedia.where(post_target_id: target_scope.where(post_id: visible).select(:id)).select(:media_asset_id)
      scope.where(id: shared).or(scope.where(id: own)).or(scope.where(source_asset_id: shared)).or(scope.where(source_asset_id: own))
    end

    def allow_edit_post?(post)
      return true if owner?
      return false unless workspace_allowed?("compose")
      return true if !restricted? && membership&.editor?

      targets = post.post_targets
      if targets.exists?
        targets.where.not(social_account_id: accounts("edit_drafts").select(:id)).none? &&
          targets.editable.where.not(state: "draft").where.not(social_account_id: accounts("publish").select(:id)).none?
      else
        post.created_by == user.id && accounts("edit_drafts").exists?
      end
    end

    def allow_manage_queue?(account)
      return false unless workspace_allowed?("manage_queues") && accounts("publish").exists?(id: account.id)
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
        if rule["account_id"]
          accounts(permission).exists?(id: rule["account_id"])
        elsif ACCOUNT.key?(permission)
          all_accounts_allowed?(permission)
        else
          workspace_allowed?(permission)
        end
      end
    end

    private

    def rules
      @rules ||= membership ? membership.access_groups.flat_map(&:rules) : []
    end

    # Workspace permissions and all-accounts grants: rules without an account.
    def granted?(permission, account_id)
      decide(rules.select { |rule| rule["permission"] == permission && rule["account_id"] == account_id })
    end

    # One account: its own rules and any all-accounts rule. A deny on either wins.
    def account_granted?(permission, account_id)
      decide(rules.select { |rule| rule["permission"] == permission && (rule["account_id"].nil? || rule["account_id"] == account_id) })
    end

    def decide(matching)
      matching.any? { |rule| rule["effect"] == "allow" } && matching.none? { |rule| rule["effect"] == "deny" }
    end
  end
end

# GLOSSARY: Access::WorkspacePolicy
#   ACCOUNT                   Registry of account permissions.
#   FEATURES, WORKSPACE       Interface permissions by area, and the flat registry.
#   VIEWER, EDITOR            Interface permissions of members not managed by groups.
#   owner?                    Server admins and workspace owners: every permission.
#   restricted?               Members whose access comes from permission groups.
#   workspace_allowed?(p)     Whether an interface permission is allowed in the workspace.
#   accounts(permission)      Account scope after applying deny precedence and all-accounts grants.
#   allow_account_secrets?(account)  Reconnect: manage_connections plus manage_secrets for that account.
#   allow_new_account_secrets?  Connect and relay links: manage_connections plus manage_secrets for all accounts.
#   all_accounts_allowed?(p)  Whether a permission covers every account, including future ones.
#   target_scope(permission)  Applies a permission to destination rows.
#   posts                     Excludes shared posts with inaccessible destinations.
#   media                     Restricted members see their own uploads, unless a group lets them organise
#                             the library.
#   post_media                Media on visible posts, for previews.
#   allow_edit_post?(post)    Needs Write, edit and schedule posts plus edit (and, past drafts, publish)
#                             access to every destination.
#   allow_manage_queue?(account)  Needs Edit queue schedules and publish access; leaves queues with hidden
#                             live targets to owners.
#   can_delegate?(group)      Allows delegation only within the actor's own grants.
#   (private)
#   rules                     The member's group rules.
#   granted?(permission, account_id)  Workspace permissions and all-accounts grants: rules without an account.
#   account_granted?(permission, account_id)  One account: its own rules and any all-accounts rule.
#   decide(matching)          Allowed when a rule allows and none denies.

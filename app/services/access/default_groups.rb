# frozen_string_literal: true

module Access
  # Permission groups every workspace starts with. Account permissions are
  # granted for all accounts, so accounts connected later are covered too.
  # The groups are ordinary groups afterwards: owners may edit, copy or delete them.
  module DefaultGroups
    POSTS = %w[view_queue view_calendar view_drafts view_history search view_media upload_media].freeze

    TEMPLATES = {
      "Post manager" => {
        accounts: %w[view_social edit_drafts publish],
        workspace: POSTS + %w[compose manage_queues]
      },
      "Content creator" => {
        accounts: %w[view_social edit_drafts],
        workspace: POSTS + %w[compose]
      },
      "Marketing manager" => {
        accounts: %w[view_social edit_drafts publish view_conversions manage_secrets],
        workspace: POSTS + %w[compose manage_queues manage_media view_insights view_finance manage_costs
                              view_accounts manage_connections manage_link_domains]
      },
      "Sales manager" => {
        accounts: %w[view_social view_conversions],
        workspace: %w[view_calendar view_history search view_insights view_finance view_customers manage_customers
                      manage_stores view_accounts]
      },
      "Read-only reviewer" => {
        accounts: %w[view_social],
        workspace: %w[view_queue view_calendar view_drafts view_history search view_media view_insights view_accounts]
      },
      "Super User" => {
        accounts: WorkspacePolicy::ACCOUNT.keys,
        workspace: WorkspacePolicy::WORKSPACE.keys
      }
    }.freeze

    module_function

    def rules_for(name)
      template = TEMPLATES.fetch(name)
      template[:workspace].map { |permission| { "permission" => permission, "effect" => "allow", "account_id" => nil } } +
        template[:accounts].map { |permission| { "permission" => permission, "effect" => "allow", "account_id" => nil } }
    end

    # Names of the default groups this workspace no longer has.
    def missing(workspace)
      TEMPLATES.keys - workspace.access_groups.pluck(:name)
    end

    # Creates the default groups the workspace is missing; returns the created groups.
    def install!(workspace)
      missing(workspace).map { |name| workspace.access_groups.create!(name: name, rules: rules_for(name)) }
    end
  end
end

# GLOSSARY: Access::DefaultGroups
#   POSTS                Interface permissions shared by the post-focused templates.
#   TEMPLATES            Default group names with their workspace and all-accounts permissions.
#   rules_for(name)      The stored rules for one template.
#   missing(workspace)   Names of the default groups this workspace no longer has.
#   install!(workspace)  Creates the missing default groups; returns them.

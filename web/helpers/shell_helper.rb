# frozen_string_literal: true

# The app shell around every signed-in page (design specifications/05,
# Navigation and information architecture; 06, The publishing desk): the
# workspace shown in the top bar, whether "New post" is offered, and the
# navigation items and shared Tabler icons.
module ShellHelper
  NavItem = Struct.new(:label, :icon, :path, :active, :count, keyword_init: true)

  # The page's workspace, or the person's first one.
  def shell_workspace
    return @shell_workspace if defined?(@shell_workspace)

    @shell_workspace = @workspace.is_a?(Workspace) ? @workspace : selectable_workspaces.order(:name).first
  end

  def shell_can_publish?
    workspace = shell_workspace
    workspace.present? && publisher?(workspace.id)
  end

  # Main areas first, then the workspace areas (rendered under a heading).
  def shell_nav_items
    scope = { workspace_id: shell_workspace&.id }.compact
    [
      [nav_item("Queue", "list-details", root_path(**scope), controller_name.in?(%w[dashboard channel_queues queue_moves])),
       nav_item("Calendar", "calendar-month", calendar_path(**scope), controller_name == "calendar"),
       nav_item("Drafts", "file-pencil", drafts_path(**scope), controller_name.in?(%w[drafts posts]), drafts_count),
       nav_item("Media", "photo", media_assets_path(**scope), controller_name == "media_assets"),
       nav_item("History", "history", history_path(**scope), controller_name == "history"),
       nav_item("Insights", "chart-bar", insights_path(**scope), controller_name == "insights")],
      [nav_item("Accounts", "users", accounts_path(**scope), controller_name.in?(%w[accounts integrations stores customers])),
       settings_nav_item].compact
    ]
  end

  # Renders a decorative icon from the bundled Tabler sprite.
  def shell_icon(name, class_name: nil)
    tag.svg(class: class_names("ui-icon", class_name), viewBox: "0 0 24 24", focusable: "false", aria: { hidden: true }) do
      tag.use(href: "#{asset_path('tabler/menu.svg')}##{name}")
    end
  end

  def publication_platform_icon(plugin)
    brand, label = {
      "bluesky" => ["bluesky", "Bluesky"], "mastodon" => ["mastodon", "Mastodon"],
      "x" => ["x", "X"], "instagram" => ["instagram", "Instagram"],
      "tiktok" => ["tiktok", "TikTok"], "youtube" => ["youtube", "YouTube"],
      "discord_yagpdb" => ["discord", "Discord"], "telegram_bot" => ["telegram", "Telegram"]
    }.fetch(plugin, [nil, plugin.humanize])
    tag.span(class: "badge neutral", title: label, data: { platform: plugin }) do
      safe_join([shell_icon(brand ? "brand-#{brand}" : "send"), tag.span(label, class: "visually-hidden")])
    end
  end

  private

  def settings_nav_item
    workspace = shell_workspace
    return unless workspace

    policy = access_policy(workspace.id)
    return unless policy.workspace_allowed?("manage_access")

    path = policy.owner? ? settings_plugins_path(workspace_id: workspace.id) : settings_members_path(workspace_id: workspace.id)
    nav_item("Settings", "settings", path, controller_path.start_with?("settings/"))
  end

  def nav_item(label, icon, path, active, count = nil)
    NavItem.new(label: label, icon: icon, path: path, active: active, count: count)
  end

  # Shared posts with targets not scheduled yet (as on the Drafts page).
  def drafts_count
    workspace = shell_workspace
    return nil unless workspace

    count = access_policy(workspace.id).posts.active.joins(:post_targets).where(post_targets: { state: "draft" }).distinct.count
    count.positive? ? count : nil
  end
end

#
# ============================================================================
# GLOSSARY: ShellHelper
# ============================================================================
#
# ShellHelper (this file)
#   NavItem (label, icon, path, active, count)
#   shell_workspace           The page's workspace, or the person's first one.
#   shell_can_publish?
#   shell_nav_items           Main areas first, then the workspace areas (rendered under a heading).
#   shell_icon(name, class_name:) Renders a decorative icon from the bundled Tabler sprite.
#   (private)
#   nav_item(label, icon, path, active, count = nil)
#   drafts_count              Shared posts with targets not scheduled yet (as on the Drafts page).

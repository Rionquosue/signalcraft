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

    @shell_workspace = @workspace.is_a?(Workspace) ? @workspace : current_user.workspaces.active.order(:name).first
  end

  def shell_can_publish?
    workspace = shell_workspace
    workspace.present? && current_user.memberships.find_by(workspace_id: workspace.id)&.can_publish?
  end

  # Main areas first, then the workspace areas (rendered under a heading).
  def shell_nav_items
    [
      [nav_item("Queue", "list-details", root_path, current_page?(root_path) || controller_name.in?(%w[channel_queues queue_moves])),
       nav_item("Calendar", "calendar-month", calendar_path, controller_name == "calendar"),
       nav_item("Drafts", "file-pencil", drafts_path, controller_name.in?(%w[drafts posts]), drafts_count),
       nav_item("Media", "photo", media_assets_path, controller_name == "media_assets"),
       nav_item("History", "history", history_path, controller_name == "history"),
       nav_item("Insights", "chart-bar", insights_path, controller_name == "insights")],
      [nav_item("Accounts", "users", accounts_path, controller_name.in?(%w[accounts integrations stores customers])),
       nav_item("Settings", "settings", settings_plugins_path, controller_path.start_with?("settings/"))]
    ]
  end

  # Renders a decorative icon from the bundled Tabler sprite.
  def shell_icon(name, class_name: nil)
    tag.svg(class: class_names("ui-icon", class_name), viewBox: "0 0 24 24", focusable: "false", aria: { hidden: true }) do
      tag.use(href: "#{asset_path('tabler/menu.svg')}##{name}")
    end
  end

  private

  def nav_item(label, icon, path, active, count = nil)
    NavItem.new(label: label, icon: icon, path: path, active: active, count: count)
  end

  # Shared posts with targets not scheduled yet (as on the Drafts page).
  def drafts_count
    workspace = shell_workspace
    return nil unless workspace

    count = workspace.posts.active.joins(:post_targets).where(post_targets: { state: "draft" }).distinct.count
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

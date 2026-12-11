# frozen_string_literal: true

# Workspace settings (design specifications/11-6): finds the workspace and
# refuses members without the Workspace settings permission.
module OwnerSettings
  extend ActiveSupport::Concern

  included do
    include WorkspaceAccess
    before_action :set_owner_workspace
  end

  private

  def set_owner_workspace
    @workspace = selected_workspace(params[:workspace_id])
    raise ActiveRecord::RecordNotFound unless @workspace
    require_workspace_permission!(@workspace.id, "manage_workspace")
  end
end

#
# ============================================================================
# GLOSSARY: OwnerSettings
# ============================================================================
#
# OwnerSettings (this file)
#   (private)
#   set_owner_workspace

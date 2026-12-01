# frozen_string_literal: true

# Settings pages only owners may use (design specifications/11-6): finds the
# workspace and refuses everyone else.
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
    raise WorkspaceAccess::Forbidden unless membership_for(@workspace.id).owner?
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

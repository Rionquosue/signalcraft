# frozen_string_literal: true

module Settings
  # Settings → Workspace (design specifications/11-6): name, default
  # timezone, reporting currency and attribution settings (09). Owners only.
  class WorkspacesController < ApplicationController
    include OwnerSettings

    def edit; end

    def update
      attributes = params.require(:workspace).permit(:name, :default_timezone, :reporting_currency,
                                                     :attribution_window_days, :attribution_half_life_hours)
      insights_changed = %w[reporting_currency attribution_window_days attribution_half_life_hours]
                         .any? { |key| attributes.key?(key) && attributes[key].to_s != @workspace.public_send(key).to_s }
      if @workspace.update(attributes)
        AuditEvent.record!(action: "workspace.updated", workspace: @workspace, details: attributes.to_h)
        notice = "Workspace settings saved."
        notice += " Insights are recalculated in tonight's run." if insights_changed
        redirect_to edit_settings_workspace_path(workspace_id: @workspace.id), notice: notice
      else
        flash.now[:alert] = @workspace.errors.full_messages.to_sentence
        render :edit, status: :unprocessable_content
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Settings::WorkspacesController
# ============================================================================
#
# Settings::WorkspacesController (this file)
#   edit
#   update

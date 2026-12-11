# frozen_string_literal: true

module Settings
  # Settings → Tracked links (design specifications/09): the domains, besides
  # store products, that tracked links may point at. Needs Tracked link domains.
  class LinkDomainsController < ApplicationController
    include WorkspaceAccess

    before_action :set_workspace

    def index
      @domains = @workspace.approved_link_domains.order(:domain)
      @domain = ApprovedLinkDomain.new
    end

    def create
      @domain = ApprovedLinkDomain.new(workspace: @workspace, domain: params.dig(:approved_link_domain, :domain), creator: current_user)
      if @domain.save
        AuditEvent.record!(action: "link_domain.approved", workspace: @workspace, details: { domain: @domain.domain })
        redirect_to settings_link_domains_path(workspace_id: @workspace.id), notice: "#{@domain.domain} can now be tracked."
      else
        @domains = ApprovedLinkDomain.where(workspace_id: @workspace.id).order(:domain)
        flash.now[:alert] = @domain.errors.full_messages.to_sentence
        render :index, status: :unprocessable_content
      end
    end

    def destroy
      domain = @workspace.approved_link_domains.find_by!(domain: params[:name])
      domain.destroy!
      AuditEvent.record!(action: "link_domain.removed", workspace: @workspace, details: { domain: domain.domain })
      redirect_to settings_link_domains_path(workspace_id: @workspace.id),
                  notice: "Links to #{domain.domain} are no longer tracked in new posts."
    end

    private

    def set_workspace
      @workspace = selected_workspace(params[:workspace_id])
      raise ActiveRecord::RecordNotFound unless @workspace
      require_workspace_permission!(@workspace.id, "manage_link_domains")
    end
  end
end

#
# ============================================================================
# GLOSSARY: Settings::LinkDomainsController
# ============================================================================
#
# Settings::LinkDomainsController (this file)
#   index
#   create
#   destroy
#   (private)
#   set_workspace

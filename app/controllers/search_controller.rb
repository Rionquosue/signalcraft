# frozen_string_literal: true

# /search?q=… (design specifications/11-7): grouped results for the current
# workspace only.
class SearchController < ApplicationController
  include WorkspaceAccess

  def show
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace
    require_page!(@workspace.id, "search")

    @query = params[:q].to_s.strip
    @search = Search.new(@workspace, @query, policy: access_policy(@workspace.id))
    @results = @search.results
  end
end

#
# ============================================================================
# GLOSSARY: SearchController
# ============================================================================
#
# SearchController (this file)
#   show

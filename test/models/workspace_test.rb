# frozen_string_literal: true

require "test_helper"

class WorkspaceTest < ActiveSupport::TestCase
  test "stores a media quota above the 32-bit integer range" do
    workspace = Workspace.create!(name: "Large quota", media_quota_bytes: 10_737_418_240)
    assert_equal 10_737_418_240, workspace.reload.media_quota_bytes
  end
end

#
# ============================================================================
# GLOSSARY: WorkspaceTest
# ============================================================================
#
# WorkspaceTest (this file)
#   test "stores a media quota above the 32-bit integer range"

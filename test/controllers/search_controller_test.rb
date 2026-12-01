# frozen_string_literal: true

require "test_helper"

# Top-bar search (design specifications/11-7).
class SearchControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:alice) }

  test "finds posts by shared or per-platform text, media by file name, and accounts" do
    target = new_target(body: "Shared text")
    target.edit_for_platform!(by: users(:alice), body: "Fresh Tortilla recipe")
    original_asset(name: "food/tortilla.png")
    get search_path(q: "tortilla")

    assert_select "#search-posts ~ .search-list a", "Shared text"
    assert_select ".search-group .media-item .name", "tortilla.png"
    get search_path(q: "studio")
    assert_select "#search-accounts ~ .search-list a", /Studio/
  end

  test "only the current workspace is searched, and short queries ask for more" do
    Post.create!(workspace: workspaces(:other), body: "Tortilla elsewhere")
    get search_path(q: "elsewhere")
    assert_select ".empty", /Nothing matches/

    get search_path(q: "t")
    assert_select ".sub", "Type at least 2 characters."
  end

  test "the top bar has a search box" do
    get root_path
    assert_select ".topbar form[role=search] input[name=q]"
  end
end

#
# ============================================================================
# GLOSSARY: SearchControllerTest
# ============================================================================
#
# SearchControllerTest (this file)
#   test "finds posts by shared or per-platform text, media by file name, and accounts"
#   test "only the current workspace is searched, and short queries ask for more"
#   test "the top bar has a search box"

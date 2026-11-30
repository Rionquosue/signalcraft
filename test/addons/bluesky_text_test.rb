# frozen_string_literal: true

require "test_helper"

class BlueskyTextTest < ActiveSupport::TestCase
  Text = SignalcraftBluesky::Text

  test "counts graphemes, not code points" do
    assert_equal 1, Text.graphemes("👍🏽")
    assert_equal 1, Text.graphemes("é")
    assert_equal 1, Text.graphemes("👨‍👩‍👧")
    assert_empty Text.problems("e\u0301" * 300)
    refute_empty Text.problems("a" * 301)
  end

  test "facet offsets are UTF-8 byte offsets and drop trailing punctuation" do
    text = "日本語 https://例え.jp/x と (https://a.test/b)."
    facets = Text.link_facets(text)
    assert_equal ["https://例え.jp/x", "https://a.test/b"], facets.map { |f| f.dig("features", 0, "uri") }
    facets.each do |facet|
      assert_equal facet.dig("features", 0, "uri"), text.byteslice(facet.dig("index", "byteStart")...facet.dig("index", "byteEnd"))
    end
  end
end

#
# ============================================================================
# GLOSSARY: BlueskyTextTest
# ============================================================================
#
# BlueskyTextTest (this file)
#   test "counts graphemes, not code points"
#   test "facet offsets are UTF-8 byte offsets and drop trailing punctuation"

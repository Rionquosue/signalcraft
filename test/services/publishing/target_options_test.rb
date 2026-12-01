# frozen_string_literal: true

require "test_helper"

class Publishing::TargetOptionsTest < ActiveSupport::TestCase
  Plugin = Struct.new(:manifest)
  PLUGIN = Plugin.new({ "target_options" => [
    { "key" => "visibility", "type" => "enum", "values" => %w[public unlisted private] },
    { "key" => "content_warning", "type" => "string", "max_length" => 10 },
    { "key" => "sensitive", "type" => "boolean" }
  ] })

  test "cleans declared values and drops blanks" do
    assert_equal({ "visibility" => "unlisted", "sensitive" => true },
                 Publishing::TargetOptions.clean(PLUGIN, { "visibility" => "unlisted", "content_warning" => " ", "sensitive" => "1" }))
  end

  test "refuses unknown keys, values outside the list and text that is too long" do
    assert_raises(Publishing::TargetOptions::Invalid) { Publishing::TargetOptions.clean(PLUGIN, { "colour" => "red" }) }
    assert_raises(Publishing::TargetOptions::Invalid) { Publishing::TargetOptions.clean(PLUGIN, { "visibility" => "secret" }) }
    assert_raises(Publishing::TargetOptions::Invalid) { Publishing::TargetOptions.clean(PLUGIN, { "content_warning" => "x" * 11 }) }
  end

  test "merges only declared options over the workspace settings" do
    merged = Publishing::TargetOptions.merge({ "visibility" => "public", "content_warning" => "CW" }, PLUGIN,
                                             { "visibility" => "private", "other" => "x" })
    assert_equal({ "visibility" => "private", "content_warning" => "CW" }, merged)
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::TargetOptionsTest
# ============================================================================
#
# Publishing::TargetOptionsTest (this file)
#   Plugin (manifest)
#   PLUGIN
#   test "cleans declared values and drops blanks"
#   test "refuses unknown keys, values outside the list and text that is too long"
#   test "merges only declared options over the workspace settings"

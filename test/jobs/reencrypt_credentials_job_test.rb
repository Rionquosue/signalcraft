# frozen_string_literal: true

require "test_helper"

class ReencryptCredentialsJobTest < ActiveSupport::TestCase
  test "covers every encrypted model and leaves values readable" do
    assert_includes ReencryptCredentialsJob.models, SocialAccount
    assert_includes ReencryptCredentialsJob.models, OauthState
    account = social_accounts(:studio_bluesky)
    account.update!(credentials: '{"token":"t"}')
    before = account.reload.read_attribute_before_type_cast(:credentials)

    assert_operator ReencryptCredentialsJob.perform_now, :>=, 1
    account.reload
    assert_equal '{"token":"t"}', account.credentials
    refute_equal before, account.read_attribute_before_type_cast(:credentials), "fresh ciphertext"
  end
end

#
# ============================================================================
# GLOSSARY: ReencryptCredentialsJobTest
# ============================================================================
#
# ReencryptCredentialsJobTest (this file)
#   test "covers every encrypted model and leaves values readable"

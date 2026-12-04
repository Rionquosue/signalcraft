# frozen_string_literal: true

require "test_helper"

# Browsers apply form-action to the redirect after Connect, so the Accounts
# page must allow provider origins; other pages stay limited to 'self'.
class AccountsCspTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:bob) }

  test "the Accounts page lets Connect forms redirect to an HTTPS provider" do
    get accounts_path
    assert_response :success
    assert_includes form_action, "https:"
  end

  test "other pages keep form-action to the app itself" do
    get root_path
    assert_equal "form-action 'self'", form_action
  end

  def form_action
    response.headers["Content-Security-Policy"].to_s.split(";").map(&:strip).find { |d| d.start_with?("form-action") }
  end
end

#
# ============================================================================
# GLOSSARY: AccountsCspTest
# ============================================================================
#
# AccountsCspTest (this file)
#   test "the Accounts page lets Connect forms redirect to an HTTPS provider"
#   test "other pages keep form-action to the app itself"
#   form_action

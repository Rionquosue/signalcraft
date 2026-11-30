# frozen_string_literal: true

require "test_helper"

# A full key rotation (design specifications/02, Key rotation): append a new
# primary key, re-encrypt, then drop the old key; stored credentials stay
# readable and a dump without the keys shows no plaintext.
class KeyRotationTest < ActiveSupport::TestCase
  def with_primary_keys(keys)
    config = ActiveRecord::Encryption.config
    original = config.primary_key
    config.primary_key = keys
    ActiveRecord::Encryption.reset_default_context
    yield
  ensure
    config.primary_key = original
    ActiveRecord::Encryption.reset_default_context
  end

  test "credentials survive appending a key, re-encrypting and removing the old key" do
    old_keys = Array(ActiveRecord::Encryption.config.primary_key)
    new_key = SecureRandom.alphanumeric(32)
    account = social_accounts(:studio_bluesky)
    account.update!(credentials: '{"token":"secret-token"}')
    raw = -> { SocialAccount.connection.select_value("SELECT credentials FROM social_accounts WHERE id = #{SocialAccount.connection.quote(account.id)}") }
    refute_includes raw.call, "secret-token", "ciphertext only in the database"

    with_primary_keys(old_keys + [new_key]) do
      ReencryptCredentialsJob.perform_now
    end
    with_primary_keys([new_key]) do
      assert_equal '{"token":"secret-token"}', SocialAccount.find(account.id).credentials
    end
    with_primary_keys(old_keys) do
      assert_raises(ActiveRecord::Encryption::Errors::Decryption) { SocialAccount.find(account.id).credentials }
    end
  end
end

#
# ============================================================================
# GLOSSARY: KeyRotationTest
# ============================================================================
#
# KeyRotationTest (this file)
#   with_primary_keys(keys)
#   test "credentials survive appending a key, re-encrypting and removing the old key"

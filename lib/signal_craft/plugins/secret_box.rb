# frozen_string_literal: true

require "base64"
require "openssl"
require "securerandom"

module SignalCraft
  module Plugins
    # Encrypts the credential values kept in per-addon config files
    # (config/plugins/<id>.yml). Each value gets its own random salt; the
    # AES-256-GCM key is derived from that salt and the deployment's
    # encryption key (encryption_primary_keys, read from config/secrets), so
    # a copied config file is unreadable without the secrets folder. The
    # value's name ("x/client_secret") is authenticated with it, so a value
    # cannot be moved to another key or addon.
    #
    #   enc:v1:<salt>:<iv>:<tag>:<ciphertext>   (each part base64, no padding)
    #
    # Encryption uses the newest key (the last in the list); decryption tries
    # every key, so appending a key and re-running signalcraft:plugins:config
    # rotates values without losing them.
    module SecretBox
      class Error < StandardError; end

      PREFIX = "enc:v1:"
      INFO = "signalcraft plugin config v1"
      SALT_BYTES = 16
      IV_BYTES = 12

      module_function

      def encrypted?(value) = value.is_a?(String) && value.start_with?(PREFIX)

      def encrypt(plaintext, name:, keys: primary_keys)
        key = Array(keys).last or raise Error, "no encryption key is configured"
        salt = SecureRandom.random_bytes(SALT_BYTES)
        cipher = OpenSSL::Cipher.new("aes-256-gcm").encrypt
        cipher.key = derive(key, salt)
        iv = cipher.random_iv
        cipher.auth_data = name.to_s
        ciphertext = cipher.update(plaintext.to_s) + cipher.final
        PREFIX + [salt, iv, cipher.auth_tag, ciphertext].map { |part| b64(part) }.join(":")
      end

      def decrypt(value, name:, keys: primary_keys)
        raise Error, "#{name} is not encrypted" unless encrypted?(value)

        parts = value.delete_prefix(PREFIX).split(":", -1)
        raise Error, "#{name} is not a valid encrypted value" unless parts.size == 4

        salt, iv, tag, ciphertext = parts.map { |part| Base64.urlsafe_decode64(part) }
        Array(keys).reverse_each do |key|
          cipher = OpenSSL::Cipher.new("aes-256-gcm").decrypt
          cipher.key = derive(key, salt)
          cipher.iv = iv
          cipher.auth_tag = tag
          cipher.auth_data = name.to_s
          return (cipher.update(ciphertext) + cipher.final).force_encoding(Encoding::UTF_8)
        rescue OpenSSL::Cipher::CipherError
          next
        end
        raise Error, "#{name} cannot be decrypted with this deployment's encryption keys"
      rescue ArgumentError
        raise Error, "#{name} is not a valid encrypted value"
      end

      # True when the value was encrypted with an older key than the newest.
      def stale?(value, name:, keys: primary_keys)
        return false unless encrypted?(value)

        decrypt(value, name: name, keys: [Array(keys).last])
        false
      rescue Error
        true
      end

      def derive(key, salt)
        OpenSSL::KDF.hkdf(key.to_s, salt: salt, info: INFO, length: 32, hash: "SHA256")
      end

      def b64(bytes) = Base64.urlsafe_encode64(bytes, padding: false)

      def primary_keys = SignalCraft.settings.encryption_primary_keys
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalCraft::Plugins::SecretBox
# ============================================================================
#
# SignalCraft::Plugins::SecretBox (this file)
#   Error                     A value that cannot be encrypted or decrypted.
#   PREFIX, INFO, SALT_BYTES, IV_BYTES
#   encrypted?(value)         True for an "enc:v1:" value.
#   encrypt(plaintext, name:, keys:)  A new salt per value; key from HKDF(newest key, salt); `name` authenticated.
#   decrypt(value, name:, keys:)  Tries every key, newest first.
#   stale?(value, name:, keys:)  True when the newest key cannot decrypt it (re-encrypt after rotation).
#   derive(key, salt)         HKDF-SHA256 to a 32-byte AES key.
#   b64(bytes)
#   primary_keys              The deployment's encryption_primary_keys.

# frozen_string_literal: true

# Runs Accounts::Reencryption after a key rotation (design specifications/02,
# Key rotation); returns the number of rows re-encrypted.
class ReencryptCredentialsJob < ApplicationJob
  queue_as :maintenance

  def perform = Accounts::Reencryption.run
end

#
# ============================================================================
# GLOSSARY: ReencryptCredentialsJob
# ============================================================================
#
# ReencryptCredentialsJob (this file)
#   perform

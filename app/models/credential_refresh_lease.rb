# frozen_string_literal: true

# Who is refreshing an account's credentials, and until when (design
# specifications/02, Credential refresh).
class CredentialRefreshLease < ApplicationRecord
  self.primary_key = :social_account_id

  belongs_to :social_account
end

#
# ============================================================================
# GLOSSARY: CredentialRefreshLease
# ============================================================================
#
# CredentialRefreshLease (this file)
#   Associations              belongs_to :social_account

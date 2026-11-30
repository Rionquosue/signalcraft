# frozen_string_literal: true

module Accounts
  # Refreshes an account's credentials under a lease, never holding a
  # database lock across HTTP (design specifications/02, Credential refresh;
  # 04, Credential refresh):
  #
  # 1. take the account's lease if absent or expired, and read its
  #    credentials version (short transaction);
  # 2. call the addon's refresh_credentials with no locks held;
  # 3. store the new credentials only if the version is unchanged and the
  #    lease is still ours, then release it.
  #
  # Other jobs that find the lease taken wait (Busy) instead of refreshing
  # in parallel. A rejected refresh marks the account for reconnection and is
  # never retried in a loop.
  class CredentialRefresh
    SP = SignalCraft::SocialPublisher
    LEASE = 2.minutes
    # Refresh this long before credentials expire.
    MARGIN = 2.minutes

    class Busy < StandardError; end
    class Lost < StandardError; end

    def self.due?(account, now: Time.current)
      account.credentials_expires_at.present? && account.credentials_expires_at <= now + MARGIN
    end

    def initialize(account, owner: "#{Socket.gethostname}:#{Process.pid}:#{SecureRandom.hex(4)}", now: Time.current)
      @account = account
      @owner = owner
      @now = now
    end

    # Returns the account with fresh credentials. Raises Busy when another
    # process holds the lease, and ReauthorizationRequired when the provider
    # refused the refresh.
    def run
      version = acquire!
      raise Busy, "another process is refreshing #{@account.id}" unless version

      begin
        addon = Publishing::Addons.publisher_for(@account.plugin)
        raise SP::ReauthorizationRequired, "This addon cannot renew its sign-in." unless addon.respond_to?(:refresh_credentials)

        context = AuthContext.new(app_registration: @account.plugin_app_registration, workspace: @account.workspace,
                                  social_account: @account)
        credential_set = addon.refresh_credentials(context: context)
        store!(version, credential_set)
      rescue SP::ReauthorizationRequired
        @account.update!(connection_status: "reauthorization_required")
        AuditEvent.record!(action: "account.reauthorization_required", workspace: @account.workspace,
                           subject: @account, actor: nil)
        raise
      ensure
        release!
      end
      @account.reload
    end

    private

    # Inserts or takes over an expired lease; returns the credentials version
    # read under it, or nil when another owner holds a live lease.
    def acquire!
      SocialAccount.transaction do
        taken = CredentialRefreshLease.connection.exec_query(<<~SQL, "lease", [@account.id, @owner, @now, @now + LEASE]).rows.any?
          INSERT INTO credential_refresh_leases (social_account_id, lease_owner, acquired_at, lease_expires_at)
          VALUES ($1, $2, $3, $4)
          ON CONFLICT (social_account_id) DO UPDATE
            SET lease_owner = EXCLUDED.lease_owner, acquired_at = EXCLUDED.acquired_at,
                lease_expires_at = EXCLUDED.lease_expires_at
            WHERE credential_refresh_leases.lease_expires_at <= EXCLUDED.acquired_at
          RETURNING social_account_id
        SQL
        taken ? SocialAccount.where(id: @account.id).pick(:credentials_version) : nil
      end
    end

    def store!(version, credential_set)
      SocialAccount.transaction do
        lease = CredentialRefreshLease.lock.find_by(social_account_id: @account.id, lease_owner: @owner)
        raise Lost, "the refresh lease expired before the credentials were stored" unless lease && lease.lease_expires_at > Time.current

        account = SocialAccount.lock.find(@account.id)
        raise Lost, "the credentials changed during the refresh" unless account.credentials_version == version

        account.update!(credentials: JSON.generate(credential_set.credentials),
                        credentials_expires_at: credential_set.expires_at, credentials_version: version + 1,
                        granted_scopes: Array(credential_set.scopes.presence || account.granted_scopes))
      end
    end

    def release!
      CredentialRefreshLease.where(social_account_id: @account.id, lease_owner: @owner).delete_all
    end
  end
end

#
# ============================================================================
# GLOSSARY: Accounts::CredentialRefresh
# ============================================================================
#
# Accounts::CredentialRefresh (this file)
#   SP
#   LEASE
#   MARGIN                    Refresh this long before credentials expire.
#   self.due?(account, now: Time.current)
#   initialize(account, owner:)
#   run                       Returns the account with fresh credentials.
#   (private)
#   acquire!                  Inserts or takes over an expired lease; returns the credentials version read under
#                             it, or nil when another owner holds a live lease.
#   store!(version, credential_set)
#   release!

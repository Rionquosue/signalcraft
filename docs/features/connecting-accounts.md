# Connecting accounts

## What it does

Connects social accounts to a workspace through their addon, keeps their
sign-in fresh, and lets members with the permission to connect and
disconnect social accounts reconnect or disconnect them.

## How to use it

Accounts (`/accounts`) lists connected accounts with Reconnect and
Disconnect, and a Connect button per enabled addon. Depending on the addon,
Connect opens the provider's sign-in page (OAuth) or a short form (app
password or API key). Disconnecting deletes the stored sign-in; scheduled
posts to that account wait until it's reconnected.

## How it works

- **OAuth:** the host owns the state: single-use, bound to the session,
  valid for 10 minutes, with PKCE. Reconnecting must return the same
  provider account.
- **Sign-in beside a form:** an addon can offer an OAuth sign-in next to its
  credential form (Bluesky's atproto OAuth). The host then keeps the
  addon's own sign-in state, encrypted, with the pending sign-in
  (`oauth_states.addon_state`, schema 1.6).
- **Provider apps:** the first Connect for a server creates its app
  registration. Mastodon registers an app on each server (`register_app`);
  X, YouTube, TikTok and Instagram use the operator's app from
  `provider_app_credentials`, and without an entry there the page says the
  server isn't set up for that provider.
- **Leaving for the provider:** browsers check the page's `form-action`
  policy against the redirect after Connect, so the Accounts page allows
  any HTTPS origin there; other pages keep `'self'`.
- **Credential forms:** the addon declares fields; secrets are never shown
  again after saving.
- **Storage:** credentials are encrypted with Active Record encryption.
  After a key rotation, `bin/rails signalcraft:reencrypt` (or
  `ReencryptCredentialsJob`) re-encrypts every encrypted column
  (`Accounts::Reencryption`).
- **Refresh:** before expiry, and after an `AuthenticationExpired` error,
  under a per-account lease with a version check, so concurrent workers make
  one provider call. A rejected refresh leads to "Reconnect", not a loop.

## Code

| Part | Where |
|---|---|
| Pages | `AccountsController`, `IntegrationsController` |
| Connecting | `Accounts::Connection`, `Accounts::AuthContext`, `OauthState` |
| Refresh | `Accounts::CredentialRefresh`, `CredentialRefreshLease` |
| Key rotation | `Accounts::Reencryption`, `ReencryptCredentialsJob` |
| Models | `SocialAccount`, `PluginAppRegistration` |

## Settings

`encryption_primary_keys` (several during rotation),
`encryption_key_derivation_salt`, `provider_app_credentials`.

## Tests

`accounts_controller_test`, `accounts_csp_test`, `connection_test`,
`credential_refresh_test`, `reencryption_test`, `key_rotation_test`, and
each addon test.

## Not built yet

Nothing; profile links are described in [tracked-links.md](tracked-links.md).

Group-managed members need View social activity for an existing connection and Manage social connections to manage it. Reconnecting an account also needs Manage sign-in secrets for that account; connecting a new account or creating a relay pull link needs it for all accounts. A new connection receives no automatic account grant. See [User management and permissions](user-management.md).

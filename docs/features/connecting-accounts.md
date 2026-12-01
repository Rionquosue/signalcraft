# Connecting accounts

## What it does

Connects social accounts to a workspace through their addon, keeps their
sign-in fresh, and lets owners reconnect or disconnect them.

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

`accounts_controller_test`, `credential_refresh_test`, `reencryption_test`,
`key_rotation_test`, and each addon test.

## Not built yet

Nothing; profile links are described in [tracked-links.md](tracked-links.md).

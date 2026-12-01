# Sign-in, users and workspaces

## What it does

People sign in with an e-mail address and password. Each person belongs to
one or more workspaces with a role; everything else (accounts, posts, media
index, stores) belongs to a workspace.

## How to use it

Sign in at `/session/new`; sign out from the header. A first user and
workspace are created from the console (see DEVELOPMENT.md, Local setup).

## Members, invitations and settings

- **Settings → Members** (owners): change roles, remove members, invite by
  e-mail and role. SignalCraft sends no e-mail: the invitation link is shown
  once to copy and send; it works once and expires in 7 days, and pending
  invitations can be revoked. The last owner can't be demoted or removed.
- **Accepting** (`/invitations/{token}`): signed in with the invited
  address, "Join"; not signed in, sign in or create the account with that
  address.
- **Settings → Workspace** (owners): name, default timezone, reporting
  currency, attribution window and click half-life.
- **Preferences** (everyone, from the menu with your name): display
  timezone and 12- or 24-hour time, used by the queue, calendar, history,
  composer and drafts.

## How it works

- Passwords use bcrypt at `bcrypt_cost` (Rails 8.1 has no Argon2id option
  yet); hashes are upgraded at sign-in when the cost rises, and the database
  rejects anything that isn't a recognized hash.
- Session tokens are stored only as digests. Sign-in attempts are rate
  limited per address and IP (`LoginThrottle`) and audited.
- Every query is scoped to a workspace the person belongs to; IDs alone give
  no access. Owner-only actions (Settings → Plugins, tracked-link domains)
  check the membership role.

## Code

| Part | Where |
|---|---|
| Sign-in | `SessionsController`, `Authentication` concern, `Session`, `LoginThrottle` |
| Users and roles | `User`, `Membership`, `Invitation`, `Workspace` |
| Settings pages | `Settings::MembersController`, `Settings::InvitationsController`, `Settings::WorkspacesController`, `OwnerSettings` |
| Accepting and preferences | `InvitationsController`, `PreferencesController` |
| Workspace scoping | `WorkspaceAccess` concern |
| Audit | `AuditEvent` |

## Settings

`bcrypt_cost`, `password_hash_algorithm`.

## Tests

`sessions_controller_test`, `user_test`, `session_test`, `login_throttle_test`,
`membership_test`, `audit_event_test`, `settings/members_controller_test`.

## Not built yet

- Argon2id, when Rails supports it.

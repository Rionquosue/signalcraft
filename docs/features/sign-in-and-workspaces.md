# Sign-in, users and workspaces

## What it does

People sign in with an e-mail address and password. Each person belongs to
one or more workspaces through a membership. Accounts, posts, media index entries, and stores belong to a workspace. Server administrators can open every active workspace.

## How to use it

Sign in at `/session/new`; sign out from the header. A first user and
workspace are created from the console (see DEVELOPMENT.md, Local setup).

## Members, invitations and settings

- **Settings → User management** lets workspace owners and delegated access managers maintain groups and invite members. Workspace owners also change owner roles and remove members. SignalCraft displays a single-use invitation link for the sender to copy. It expires after seven days or on revocation. See [User management and permissions](user-management.md).
- **Accepting** (`/invitations/{token}`): signed in with the invited
  address, "Join"; not signed in, sign in or create the account with that
  address.
- **Settings → Workspace** (Workspace settings permission): name, default timezone, reporting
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
- Workspace and account IDs are checked against the signed-in user’s effective access. Each page and Settings tab needs its own permission; members not in permission groups keep their role's access, and Settings stays with owners and server administrators for them.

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

The **Dark mode** switch sits immediately above **Settings** in the sidebar and phone menu. Its sun and moon indicate light and dark. SignalCraft follows the system until you switch themes, then saves your choice in the browser and applies it on the sign-in page as well.

The main rail and phone menu share the bundled Tabler outline icons. The compact rail retains accessible names for every destination.

Theme simulation tests cover system preference, the sidebar and phone menu staying in sync, browser storage and Turbo navigation.

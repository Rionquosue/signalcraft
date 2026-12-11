# Members and workspace settings — specification sheet

Specification 1.1 • 7 December 2026 • Implementation contract

## Purpose

Defines User management, invitations, workspace settings, and each person’s display preferences. See the [permission reference and backend extension guide](../docs/features/user-management.md).

## Roles and groups

Server administrators can administer any active workspace. Workspace owners administer their own workspace. Every workspace retains an owner. Existing ordinary editor and viewer memberships retain their previous access until an administrator saves their group assignments. A new ordinary member starts with no grants.

Groups belong to a workspace. An ordinary member can hold multiple groups and gets every permission any of them allows. Interface permissions apply to the workspace; account permissions apply to all accounts, including accounts connected later, or to one account. Anything not allowed is denied. Deny rules stored before interface permissions still take precedence across groups; the editor no longer creates them. Edit and publish require account visibility. Conversion rates can be granted independently.

## Settings → User management

- Lists members (name, e-mail, role, joined) and pending invitations
  (e-mail, role, expires, invited by).
- **Change role:** a select per member; refused for the last owner with "A
  workspace needs at least one owner."
- **Remove:** confirms with "{name} loses access to this workspace. Their
  posts stay." Refused for the last owner.
- **Invite:** e-mail and role. SignalCraft doesn't send e-mail in v1: the
  invitation link is shown once with **Copy** and "Send this link to {email}.
  It works once and expires in 7 days."
- **Revoke** a pending invitation; the link stops working at once.

- **Permission groups**: choose a group, then set Allow or Deny for each interface permission (one per area of the app), for All accounts, and for each account. Anything not allowed is denied. Groups can be copied and renamed. Every workspace starts with the default groups Post manager, Content creator, Marketing manager, Sales manager, Read-only reviewer and Super User (see docs/features/user-management.md). Assign groups through the member row. Saving an empty assignment removes group grants.
- **Delegated access managers** can invite ordinary members and manage rules and assignments within their own effective grants. Workspace owners and server administrators manage owner roles and membership removal.
- **Private accounts** are omitted from account selectors, search, drafts, calendar, queue, history, and account-level reporting without the corresponding grant. Shared posts require visibility for all destinations.

## Accepting an invitation

- `/invitations/{token}`: if signed in with the invited e-mail, **Join
  {workspace}** adds the membership. Signed in as someone else: "This
  invitation is for {email}." with Sign out.
- Not signed in: if an account exists for that e-mail, sign in first; if
  not, a short form (name, password) creates the account with that e-mail.
- Tokens are stored only as digests (existing), single use, and expire after
  7 days. Accepting is audited.

## Settings → Workspace (Workspace settings permission)

Name, default timezone, reporting currency, attribution window and half-life
(09). Changing the reporting currency or attribution settings recomputes
Insights in the next nightly run and says so.

## Display preferences (everyone)

On the user menu: display timezone (existing `users.timezone`) and time
format (`24-hour` or `12-hour`, new column `users.time_format`, default
`24h`). Used by the queue, calendar, history and composer.

## Data

| Change | Detail |
|---|---|
| `users.server_admin` | Global administrator flag, changed by the server operator. |
| `memberships.group_managed` | Enables explicit permission groups for ordinary members. |
| `access_groups` and `access_group_assignments` | Workspace-local definitions and assignments protected by composite foreign keys. |
| `users.time_format` | `text NOT NULL DEFAULT '24h' CHECK (time_format IN ('24h', '12h'))` |

## Code outline

`Access::WorkspacePolicy`, `Access::DefaultGroups`, `WorkspaceAccess`, `Settings::AccessGroupsController`,
`Settings::MembersController`, `Settings::InvitationsController`,
`InvitationsController` (accept), `Settings::WorkspacesController`,
`PreferencesController`; a `time_format` helper used by every time display.

## Acceptance criteria

- An owner invites a member. Accepting creates a membership with no group grants. A reused or revoked link fails.
- An administrator can assign publishing and conversion access to an approved account without granting access to another account or to sales data.
- Explicit denies win over grants. Direct requests enforce the same restrictions as Settings and the workspace pages.
- Delegated managers cannot assign permissions beyond their own effective grants.
- The last owner can't be demoted or removed.
- Switching to 12-hour shows "9:30 am" on the queue, calendar and history.

## Changes to other sheets

- 08 describes time preferences and the permission tables and flags.
- 05: Settings area wording above.

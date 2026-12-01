# Members and workspace settings — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Adds the Settings screens of sheet 05 that don't exist: workspace members and
invitations, workspace settings, and each person's display preferences. The
data model (users, workspaces, memberships, invitations) exists already.

## Roles

| Role | Can |
|---|---|
| Owner | Everything, including members, plugins, stores, tracked-link sites and workspace settings |
| Editor | Write, schedule and publish posts; manage media; connect and reconnect social accounts |
| Viewer | See everything except secrets; change nothing |

A workspace always keeps at least one owner (enforced today in `Membership`).

## Settings → Members (owners)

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

## Accepting an invitation

- `/invitations/{token}`: if signed in with the invited e-mail, **Join
  {workspace}** adds the membership. Signed in as someone else: "This
  invitation is for {email}." with Sign out.
- Not signed in: if an account exists for that e-mail, sign in first; if
  not, a short form (name, password) creates the account with that e-mail.
- Tokens are stored only as digests (existing), single use, and expire after
  7 days. Accepting is audited.

## Settings → Workspace (owners)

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
| `users.time_format` | `text NOT NULL DEFAULT '24h' CHECK (time_format IN ('24h', '12h'))` |

## Code outline

`Settings::MembersController`, `Settings::InvitationsController`,
`InvitationsController` (accept), `Settings::WorkspacesController`,
`PreferencesController`; a `time_format` helper used by every time display.

## Acceptance criteria

- An owner invites an editor; the link creates the account and joins as
  editor; reusing the link fails; a revoked link fails.
- A viewer can open every page but every form and action is hidden or
  refused (a direct request is refused with "Your role in this workspace
  can't make that change.").
- The last owner can't be demoted or removed.
- Switching to 12-hour shows "9:30 am" on the queue, calendar and history.

## Changes to other sheets

- 08: `users.time_format` (schema 1.5).
- 05: Settings area wording above.

# User management and permissions

Open **Settings → User management** in the workspace you administer. Create a permission group, choose **Allow**, **Deny**, or **No rule** for each account or workspace permission, and save it. In the member row, select the groups that apply and choose **Save groups**. Group names are local to the workspace. A member can belong to several groups. The header’s user menu offers workspace switching when more than one workspace is available.

## Permission reference

| Permission | Scope | What it grants |
|---|---|---|
| View social activity | Account | See the account and its eligible posts in the queue, calendar, history, drafts, and search. |
| Edit drafts | Account | Create and edit drafts, upload media, and review reposts. Requires View social activity on the same account. |
| Schedule and publish | Account | Schedule, publish, reschedule, or cancel posts and administer that account’s queue. Requires View social activity. Changing content already queued for delivery also requires Edit drafts. Queues containing hidden live posts are administered by a workspace owner or server administrator. |
| View conversions | Account | See that account’s estimated conversion rates in Insights. Can be granted independently of View social activity. |
| View financial reports | Workspace | Read sales, customer details, net revenue, and costs. Account breakdowns follow account visibility. |
| Manage social connections | Workspace | Connect providers and manage existing connections and profile links for visible accounts. Store mutations also require View financial reports. |
| Manage access | Workspace | Invite ordinary members, manage groups, and assign groups within the administrator’s own grants. |
| Server administrator | Server | Administer every active workspace. A server operator grants this separately with the Rails command below. |

For a **Media Managers** group, allow the four account permissions on the relevant X, Bluesky, TikTok, and YouTube accounts. Leave Mastodon and workspace-level permissions unset. A new connection receives no automatic grant. Explicit denies override allows across all of a member’s groups. With no matching rule, the permission is denied.

Projects with shared posts must account for mixed visibility. A shared post appears only if every destination is visible to the member. Unassigned drafts are private to their author for group-managed members. Restricted library browsing and upload previews are limited to the uploader’s own items, and shared file administration stays with legacy publishers and owners. Repost review checks confirmed publications on the exact destination account. A permission change takes effect on subsequent requests. Previously scheduled publications remain workspace jobs.

New ordinary invitees start group-managed with an empty set of grants. Existing members retain their former owner, editor, or viewer access until an owner saves their group assignments. Empty assignments after that point revoke their grants. Owners retain full control of their own workspace and can invite or promote other owners. The workspace must retain an owner.

## Server administrators

Run these commands in the Rails environment as the server operator. Use the user’s UUID. Granting or revoking the flag creates an audit event.

```sh
bin/rails 'signalcraft:server_admin[USER_UUID,grant]'
bin/rails 'signalcraft:server_admin[USER_UUID,revoke]'
```

## Backend design

`users.server_admin` is global. `memberships.group_managed` enables group evaluation for one user in one workspace. `access_groups.rules` is an array of entries with a stable permission key, an effect, and an account UUID or null for workspace scope. Composite foreign keys on `access_group_assignments` keep the membership and group in the same workspace. Group edits and assignment changes are audited.

`Access::WorkspacePolicy` owns the registry, deny precedence, delegation, and scoped queries. `WorkspaceAccess` resolves the active workspace and applies the policy in Rails controllers. Read paths use policy relations as the starting point for queries. Mutation paths check the permission for the exact record or every destination before writing. Settings builds its matrix from the same registry that validates persisted rules and parses submissions.

To **add a permission**, register a stable key and label in `WorkspacePolicy::ACCOUNT` or `WORKSPACE`. Add the server-side scope or guard at the operation’s entry point. Use the same relation when rendering, counting, searching, and returning JSON. Add request tests for allow, default deny, explicit deny, cross-workspace IDs, and delegation. New keys are unset for current groups. Document any dependency and legacy behavior.

To **narrow an existing permission**, update its policy and apply it to all callers, including previews and alternate mutation paths. Split the key when administrators need to choose the old and new capabilities separately. To **retire a permission**, remove or migrate all stored rules using its key before dropping it from the registry, so existing groups remain editable. Keep account rules account-scoped when migrating. Use the [database schema specification](../../design%20specifications/08_Database_Schema_Specification.md) for changes to table structure.

## Conversion privacy

The 7-, 30-, and 90-day Insights views use distinct orders with tracked-link attribution divided by human clicks for eligible links on that account. They round to a whole percentage and hide cohorts below 100 clicks or five attributed orders. The report omits order counts, click totals, and money. Discount-code-only attribution remains in financial reporting. This is an estimate based on attribution, and rates can exceed 100% when multiple orders are credited against the same click cohort.

## Tests

See `test/controllers/settings/access_groups_controller_test.rb`, `test/controllers/conversion_access_test.rb`, and `test/controllers/settings/members_controller_test.rb`.

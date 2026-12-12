# User management and permissions

Open **Settings → User management** in the workspace you administer. Under **Permission groups**, choose a group from the **Group** list, or **New group…**. The table lists every permission with **Allow** and **Deny**; anything not set to Allow is denied. Save the group, then select the groups that apply in a member's row and choose **Save groups**. A member gets every permission allowed by any of their groups. Group names are local to the workspace. **Copy group** makes a copy named "{name} (copy)" with the name field ready to rename. The header's user menu offers workspace switching when more than one workspace is available.

The table has three parts:

- **Interface:** one permission for each area of the app, in the sections Posts, Media, Insights, Sales, Accounts and Settings. A page the member may not open is left out of the navigation, and opening it directly sends them to the first page they may open. A member with no pages sees "No access yet".
- **All accounts:** account permissions for every social account, including accounts connected later.
- **Each account:** the same account permissions for one account. A row already allowed under All accounts shows Allow and is locked.

## Default groups

Every workspace starts with these groups. Their account permissions are granted under All accounts. They are ordinary groups afterwards: edit, copy or delete them. When some are missing, owners see **Add default groups**, which recreates them.

| Group | Interface | Accounts |
|---|---|---|
| Post manager | Queue and queue settings, Calendar, Drafts, writing and scheduling posts, History, Search, Media library and uploads | View, edit drafts, schedule and publish |
| Content creator | As Post manager, without queue settings | View and edit drafts; cannot schedule or publish |
| Marketing manager | As Post manager, plus organising media, Insights, financial reports, recording costs, Accounts and social connections, tracked link domains | All five account permissions |
| Sales manager | Calendar, History, Search, Insights, financial reports, Customers (including export and forget), stores and discount codes, Accounts | View social activity and conversions |
| Read-only reviewer | Every page in Posts, the Media library, Insights and Accounts, with no changes and no financial or customer data | View social activity |
| Super User | Everything | Everything |

Content creator covers people who draft for someone else to approve and publish. Read-only reviewer covers clients and stakeholders who follow the work without changing it. A Super User is still not an owner: changing roles, removing members and inviting owners stay with workspace owners.

## Permission reference

| Permission | Section | What it grants |
|---|---|---|
| Queue | Posts | The Queue page. |
| Edit queue schedules, pause and reorder queues | Posts | Queue schedules, pause and resume, Move up and down, and dragging cards. Also needs Schedule and publish on the account. |
| Calendar | Posts | The Calendar page. |
| Drafts | Posts | The Drafts page. |
| Write, edit and schedule posts | Posts | New post, the composer, and every action on a post's destinations. The account permissions decide which accounts. |
| History | Posts | The History page. |
| Search | Posts | The search box and results. |
| Media library | Media | The Media page. Without an organising permission, group members see their own uploads. |
| Upload media | Media | Uploads on the Media page and in the composer. Also needs Edit drafts on an account. |
| Organise media | Media | New folders, protection declarations, checking a file again, and removing a file from the workspace. Shows the whole library. |
| Library files | Media | Rename, move, Trash and restore library files, and rescan the library folder. The library is shared by every workspace on the server, so changing a file needs this permission in every workspace that uses it. |
| Insights: post performance | Insights | The Insights page. Account rows follow View social activity and View conversions. |
| Financial reports | Insights | Sales, revenue, link clicks and costs in Insights and the composer. |
| Record monthly costs | Insights | The monthly cost form in Insights. |
| Customers | Sales | The Customers pages. |
| Export and forget customers | Sales | Customer CSV export and Forget. |
| Connect stores, import orders and create discount codes | Sales | The stores on the Accounts page. Also needs Financial reports. |
| Accounts | Accounts | The Accounts page. |
| Connect and disconnect social accounts, edit profile links | Accounts | Disconnect social accounts and edit profile links. Connecting and reconnecting also need Manage sign-in secrets. |
| Workspace settings | Settings | Settings → Workspace. |
| User management and permission groups | Settings | Invite ordinary members, manage groups, and assign groups within the editor's own grants. |
| Plugins | Settings | Settings → Plugins. |
| Tracked link domains | Settings | Settings → Tracked links. |
| View social activity | Account | See the account and its eligible posts in the queue, calendar, history, drafts, and search. |
| Edit drafts | Account | Create and edit drafts, upload media, and review reposts. Requires View social activity on the same account. |
| Schedule and publish | Account | Schedule, publish, reschedule, or cancel posts and administer that account's queue. Requires View social activity. Changing content already queued for delivery also requires Edit drafts. Queues containing hidden live posts are administered by a workspace owner or server administrator. |
| View conversions | Account | See that account's estimated conversion rates in Insights. Can be granted independently of View social activity. |
| Manage sign-in secrets | Account | Reconnect that account and enter its tokens, API keys and app passwords. Also needs Connect and disconnect social accounts. Connecting a new account, or creating a relay pull link, needs this permission under All accounts, because a grant for particular accounts can't cover one that isn't connected yet. The OAuth callback checks it again. Disconnect, workspace plugin settings and store credentials are not covered. |
| Server administrator | Server | Administer every active workspace. A server operator grants this separately with the Rails command below. |

Members not yet managed by groups keep their role's access. Viewers get every page in Posts, Media library, Insights, Financial reports, Customers and Accounts. Editors also get queue settings, writing posts, uploading and organising media, social connections, and stores. Library files, costs, customer export and Settings are for owners. Groups saved before interface permissions existed were given the pages their members could already open (migration `20261208000001`). Groups that allowed Connect and disconnect social accounts were given Manage sign-in secrets under All accounts, so they can still connect (migration `20261211000002`). A deny rule stored before this change still overrides allows across a member's groups; the editor no longer creates them.

Projects with shared posts must account for mixed visibility. A shared post appears only if every destination is visible to the member. Unassigned drafts are private to their author for group-managed members. Without Organise media or Library files, group members browse only their own uploads in the library; previews of media on posts they may see still load. Repost review checks confirmed publications on the exact destination account. A permission change takes effect on subsequent requests. Previously scheduled publications remain workspace jobs.

New ordinary invitees start group-managed with an empty set of grants. Existing members retain their former owner, editor, or viewer access until an owner saves their group assignments. Empty assignments after that point revoke their grants. Owners retain full control of their own workspace and can invite or promote other owners. The workspace must retain an owner.

## Server administrators

Run these commands in the Rails environment as the server operator. Use the user’s UUID. Granting or revoking the flag creates an audit event.

```sh
bin/rails 'signalcraft:server_admin[USER_UUID,grant]'
bin/rails 'signalcraft:server_admin[USER_UUID,revoke]'
```

## Backend design

`users.server_admin` is global. `memberships.group_managed` enables group evaluation for one user in one workspace. `access_groups.rules` is an array of entries with a stable permission key, an effect, and an account UUID or null. Null means workspace scope for interface permissions, and every account for account permissions. Composite foreign keys on `access_group_assignments` keep the membership and group in the same workspace. Group edits and assignment changes are audited.

`Access::WorkspacePolicy` owns the registry, deny precedence, delegation, and scoped queries. `WorkspaceAccess` resolves the active workspace and applies the policy in Rails controllers. Read paths use policy relations as the starting point for queries. Mutation paths check the permission for the exact record or every destination before writing. Settings builds its matrix from the same registry that validates persisted rules and parses submissions.

To **add a permission**, register a stable key and label in `WorkspacePolicy::ACCOUNT` or a section of `WorkspacePolicy::FEATURES`, decide whether `VIEWER` or `EDITOR` includes it, and add it to the default groups in `Access::DefaultGroups` that should have it. A new page also needs `require_page!` in its controller, an entry in `WorkspaceAccess::PAGES`, and a check in the navigation. Add the server-side scope or guard at the operation’s entry point. Use the same relation when rendering, counting, searching, and returning JSON. Add request tests for allow, default deny, explicit deny, cross-workspace IDs, and delegation. New keys are unset for current groups. Document any dependency and legacy behavior.

To **narrow an existing permission**, update its policy and apply it to all callers, including previews and alternate mutation paths. Split the key when administrators need to choose the old and new capabilities separately. To **retire a permission**, remove or migrate all stored rules using its key before dropping it from the registry, so existing groups remain editable. Keep account rules account-scoped when migrating. Use the [database schema specification](../../design%20specifications/08_Database_Schema_Specification.md) for changes to table structure.

## Conversion privacy

The 7-, 30-, and 90-day Insights views use distinct orders with tracked-link attribution divided by human clicks for eligible links on that account. They round to a whole percentage and hide cohorts below 100 clicks or five attributed orders. The report omits order counts, click totals, and money. Discount-code-only attribution remains in financial reporting. This is an estimate based on attribution, and rates can exceed 100% when multiple orders are credited against the same click cohort.

## Tests

See `test/controllers/settings/access_groups_controller_test.rb`, `test/controllers/interface_permissions_test.rb`, `test/controllers/manage_secrets_test.rb`, `test/controllers/conversion_access_test.rb`, `test/controllers/settings/members_controller_test.rb`, and `test/javascript/controllers/permission_cover_controller_test.mjs`.

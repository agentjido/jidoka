# Ten rounds of Jidoka Admin improvements

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

Mike Hostetler owns the goal and accepts the result. Codex implements and checks the changes in the current workspace. Deliver through the local Phoenix application. Use Jidoka UI and keep all new controls read-only. Local Beadwork epic `jidoka-4gm` tracks the work.

| Round | Result | Check |
| --- | --- | --- |
| 1 | An icon for every Admin menu item | Each icon is decorative and the current link has an accessible name and state. |
| 2 | A dedicated capability catalog | Browse the trusted catalog with readiness, type, ID, version, and pagination. |
| 3 | Search and filters for the catalog | Combine search, type, and readiness. Copy or reload the filtered URL. |
| 4 | Version-specific capability details | Inspect readiness, authoring flags, and available schemas. Return to the same results. |
| 5 | An Overview with current service status | Find owner setup, Agent definition storage, runtime services, and cached upgrade status from one page. |
| 6 | Direct links between related records | Follow Agent and Chat runtime entries to the corresponding saved records. Open the catalog from Agents. |
| 7 | A list of models found on local inference servers | Use the existing scan to show model IDs, server, and catalog recognition. Refresh the list with the scan. |
| 8 | Runtime load and filters | Compare readiness and queued work by partition. Filter the resident list without changing runtime state. |
| 9 | Section links on long status pages | Jump to a named panel and use its URL fragment to return to it. |
| 10 | Compact phone navigation and readable narrow layouts | Keep the current page clear, make all menu items reachable, and keep table overflow within the table area. |

```mermaid
flowchart LR
  A["jidoka-6v9 Rounds 1–4"] --> B["jidoka-4gm.1 Rounds 5–6"]
  B --> C["jidoka-4gm.2 Rounds 7–8"]
  C --> D["jidoka-4gm.3 Rounds 9–10 and final checks"]
```

Check the completed routes, filters, details, refresh behavior, and desktop and phone layouts in the Codex in-app browser. Run `mix precommit` before delivery.

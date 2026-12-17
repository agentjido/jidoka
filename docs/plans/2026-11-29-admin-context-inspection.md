# Inspect Jidoka contexts in Admin

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

Beadwork epic `jidoka-vr7`. Mike Hostetler owns the goal and accepts the result. Codex implements and checks it in the current workspace. The delivery target is nine working pages on the local Phoenix server. Authority covers local code, tests, and work records.

## Page scope

| Route | What to inspect |
| --- | --- |
| `/admin/accounts` | Authentication configuration, owner claim state, and active host binding and Link credential counts |
| `/admin/agents` | Saved definitions, capability catalog readiness, and the selected Agent's saved and running revisions |
| `/admin/chat` | Room access and member response policies, reply worker status, wait time until the next eligible reply, and reply work counts |
| `/admin/inference` | Scanned credential sources, local model servers, and harnesses alongside provider credentials, aliases, the saved Operator model, effective dictation, and recent usage |
| `/admin/realm` | Saved profiles, requested and effective permissions, archive state, and filesystem availability without opening the Realm |
| `/admin/runtime` | Configured namespace and persistence, supervised worker status, and resident instances with readiness, queue depth, and turn IDs |
| `/admin/settings` | System values, owner overrides, and the effective saved scope for each key |
| `/admin/storage` | Configured database and checkpoint adapters, definition storage health, and a read-only S3 status check |
| `/admin/system` | Application boot configuration, running VM status, cached upgrade results, and effective automatic check state |

The existing Admin scope in `lib/jidoka_admin/routes.ex` provides the same-port development routes. Use its sidebar and the shared Jidoka UI layout, table, button, and feedback components. On connected page load and Refresh, use asynchronous work for source detection and remote storage reads. Report pending, empty, disabled, and unavailable states where applicable. Read from public context functions and add narrow reads where a context lacks the required data. Keep credentials, private message text, raw Agent documents, filesystem contents, and arbitrary setting values out of the page data. Keep Operator actions in the existing Operator LiveView.

## Task order

```mermaid
flowchart LR
  A["jidoka-vr7.1 Routes and shared layout"] --> B["jidoka-vr7.2 Product context reads"]
  A --> C["jidoka-vr7.3 Operational context reads"]
  B --> D["jidoka-vr7.4 Integrated verification"]
  C --> D
```

- `jidoka-vr7.1` delivers the nine routes, sidebar entries, refresh, and shared empty and unavailable states.
- `jidoka-vr7.2` delivers Accounts, Agents, Chat, and Realm data. Verify Agent revision selection and room pagination.
- `jidoka-vr7.3` delivers Inference, Runtime, Settings, Storage, and System data. Verify the runtime unavailable state and limited display of settings values.
- `jidoka-vr7.4` checks all routes in LiveView and in the Codex in-app browser. Verify the source scan and saved model are independently visible, the selected Agent and room details, narrow layouts, and empty and unavailable data. Run `mix precommit`.

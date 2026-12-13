# Core layer index

Start with [one saved Agent](../../plans/core/README.md). A trusted host calls
`Jidoka.run/3`. Runtime selects the revision and checks the request identity.
Jido executes the Turn. SessionStore commits the transcript, outcome and index.
A confirmed retry reads that result. A missing result after possible dispatch
does not authorize another submission.

This index replaces the December 12 review order. It keeps the 29 original
areas and separates decisions from proposals. The implementation used 12
reviews because it split Turns, traces and history. See the [boundary rules](../module-boundaries.md)
before changing a dependency. Beadwork tracks work. An earlier proposal is
not a second assignment.

## Saved Agent path

| Area | Owner and current contract | Evidence or remaining check |
| --- | --- | --- |
| 1. Inference | [Inference](../../../lib/jidoka/inference.ex) resolves an approved model and account. Only the client receives the key. | [Request checks](../../../test/jidoka/inference/bound_request_test.exs). [Settings and revision selection](../../../test/jidoka_web/live/settings_live_test.exs) use owner-only operations. A separate service and automatic routing remain proposals. |
| 2. Definitions | [Agents](../../../lib/jidoka/agents.ex) validates a document and appends a revision. | [Revisions](../../../test/jidoka/agents/revisions_test.exs). Restoring a definition creates a revision when the effective selection changes. |
| 3. Execution | [Runtime](../../../lib/jidoka/runtime.ex) checks admission before sending a Turn. | [Restart and retry](../../../test/jidoka/runtime_session_test.exs). Recover only a reservation that is still safe to submit. |
| 4. Sessions | [SessionTurn](../../../lib/jidoka/runtime/session_turn.ex) limits the submitted window and preserves complete tool exchanges. | [Load tests](../../../test/load/README.md). Full transcript validation still grows with history. Measure before adding an index. |
| 5. Tools | [Operator](../../../lib/jidoka/agents/operator) owns private tool eligibility and host call limits. | [Reasoning policy](../../../test/jidoka/agents/operator_reasoning_policy_test.exs). Keep the Operator checks on shared requests. |
| 6. Memory | [Remember](../../../lib/jidoka/agents/operator/remember.ex) checks byte limits before an effect. | [Lua parity](../../../test/jidoka/operator_run_lua_test.exs). Read older multibyte keys in the original room. |
| 7. Realms | [Realm](../../../lib/jidoka/realm.ex) checks access when opening files. | [Permissions](../../../test/jidoka/realm_test.exs). An open writer retains its original grant until close. |
| 8. Chat | [Chat](../../../lib/jidoka/chat.ex) owns reply work and room history. | Separate scope. [Multiplayer](../../plans/2026-12-07-jidoka-multiplayer-link-plan.md) still needs owner decisions. |
| 9. Schedules | [HeadlessSchedule](../../../lib/jidoka/runtime/headless_schedule.ex) uses the slot as request identity. | [Restart during delivery](../../../test/jidoka/runtime_session_test.exs). Delivery can repeat after execution finishes. |
| 10. Turns, traces and history | [SessionStore](../../../lib/jidoka/runtime/session_store.ex) indexes saved outcomes. Attempt records distinguish measured zero from missing usage. | [Turns](../../plans/core/turns.md), [traces](../../plans/core/traces.md) and [history](../../plans/core/history.md). Old counters can have unknown availability. |
| 11. Storage | [Storage](../../../lib/jidoka/storage.ex) commits the Session head, block and index together. | [Session persistence](../../../test/jidoka/runtime_session_store_test.exs). Keep tests on both adapters. |
| 12. Public API | [Jidoka](../../../lib/jidoka.ex) accepts text or a Signal without a transport. | [Host contract](../../operations/embedded.md). Use a stable Turn ID when recovery matters. |
| 13. Link | [Catalog](../../../lib/jidoka_link/catalog.ex) separates local selectors from published Signals. Discovery checks transport and grants. Execution checks the actual target. | [Link tests](../../../test/jidoka_link). [Discovery](../../../test/jidoka_link/request_test.exs) checks each grant with and without an event stream. |

## Host and operations

The last column gives the next check if that area changes. These are review
ideas outside the saved Agent goal, unless a ticket says otherwise.

| Area | Source | Check at the next change |
| --- | --- | --- |
| 14. Web | [Routes](../../../lib/jidoka_web/routes.ex) | Preserve the host path and identity on reconnect. |
| 15. Administration | [Admin](../../../lib/jidoka_admin) | Recheck access between preview and download. |
| 16. Accounts | [Accounts](../../../lib/jidoka/accounts.ex) | Revoke access across host bindings. |
| 17. Authentication | [Authentication](../../../lib/jidoka/authentication.ex) | Match each compiled profile to its routes. |
| 18. Mail | [Mailer](../../../lib/jidoka/mailer.ex) | Report delivery failure without disclosing an identity. |
| 19. Vault | [Vault](../../../lib/jidoka/vault.ex) | Read existing encrypted records after restart. |
| 20. Settings | [Settings](../../../lib/jidoka/settings.ex) | Distinguish a missing preference from false or damaged data. |
| 21. Onboarding | [First run](../onboarding.md) | Keep setup safe to repeat after a disconnect. |
| 22. Repositories | [Repo](../../../lib/jidoka/repo) | Compare constraints and rollback effects on both databases. |
| 23. Jido instance | [Jido](../../../lib/jidoka/jido.ex) | Select the same instance for execution and recovery. |
| 24. Host migrations | [Migrator](../../../lib/jidoka/migrator.ex) | Preserve public version order and test upgrade from the previous host schema. |
| 25. Release | [Release](../../../lib/jidoka/release.ex) | Report recovery state after a failed migration. Hex distribution remains with `jidoka-y5c.10`. |
| 26. Startup | [Startup](../../../lib/jidoka/startup.ex) | Return actionable failures without secrets. |
| 27. Supervision | [Supervisor](../../../lib/jidoka/supervisor.ex) | Check restart order around durable workers. |
| 28. Standalone application | [Application](../../../lib/jidoka/application.ex) | Keep embedded startup independent of the standalone endpoint. |
| 29. Health and upgrades | [System](../../../lib/jidoka/system.ex) | Report stale release data separately from service health. |

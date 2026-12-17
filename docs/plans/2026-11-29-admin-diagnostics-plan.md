# Admin diagnostics and Agent Turn traces

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

Beadwork epic `jidoka-5bx`. Mike owns and accepts the result. Codex implements and checks it in the local Jidoka workspace.

Extend the same-port development Admin with read-only inspection. Use the public context APIs, Jidoka UI components, and the actual Link grant check. Show the source and age of evidence where they affect its meaning. Do not include credentials, prompt text, or tool payloads in trace summaries or diagnostic exports.

| Order | Result | Depends on | Check |
| --- | --- | --- | --- |
| 1 | Agent Turn timeline across Chat, Runtime, model attempts, and Actions | Existing reply work and Session records | Complete a model and Action Turn, open it by ID, and check links and metadata |
| 2 | Failed and delayed work inbox and exact ID lookup | Turn routes | Find a failed or delayed Turn and follow Room, Agent, and Session links |
| 3 | Agent revision comparison and configuration provenance | Existing context pages | Compare two saved versions and check saved and active values |
| 4 | Inference trends, storage integrity, and service history | Usage records, selected repository, and runtime supervision | Check window metrics, stored checkpoints and references, and recorded worker transitions |
| 5 | Managed Link access inspector | Actual Link grant evaluator | Check allow, deny, and inactive credential cases without dispatching an operation |
| 6 | Diagnostic export preview and download | Turn and system metadata | Compare preview with downloaded JSON and verify redaction |
| 7 | Verify the whole Admin workflow | All results above | Run focused tests, `mix precommit`, and check the pages in the Codex in-app browser |

Record events for new work where the current records have no historical timestamps. Label incomplete historical evidence. Keep listing and export sizes bounded. Use fixed configuration keys and explicit report fields. Keep the prior Operator controls and Studio entry available.

## Results and checks

| Beadwork task | Admin location | Evidence |
| --- | --- | --- |
| `jidoka-5bx.1` | `/admin/traces`, with links from Operator, Agents, Chat, and Runtime | The in-app browser showed a saved non-Operator model attempt and a saved Operator Action with its details expanded. Tests exercised queue, activation, submission, Runtime result, Session save, and publication through the normal Chat reply worker. |
| `jidoka-5bx.2` | `/admin/failures` and `/admin/find` | Tests covered failed and delayed Turns, retry time and reason, and lookup for all four record types. The browser showed an existing failure and opened the Operator record through lookup. |
| `jidoka-5bx.3` | Agents and Settings | Tests changed the comparison sides, checked model differences and Realm declarations, and checked the source of a saved setting. The browser displayed the revision comparison and configuration sources. |
| `jidoka-5bx.4` | Inference, Storage, and System | Tests covered request aggregation, migration status, readable checkpoints, and missing-reference status. The browser displayed inference windows, checkpoint evidence, and observed service events. |
| `jidoka-5bx.5` | `/admin/access` | Tests checked an allowed target whose operation would fail if dispatched, a denied target, a principal grant, and a revoked credential. |
| `jidoka-5bx.6` | `/admin/diagnostics` | The download button returned HTTP 200 in the in-app browser. Tests checked attachment headers, confirmed that the response matches the preview apart from display whitespace, and rejected a changed preview token. The JSON omitted conversation IDs and fixture text. A browser file write was not confirmed. |

`mix precommit` passed with 443 tests and 12 skips. The narrow browser check showed the trace and the navigation menu without horizontal overflow.

The service history keeps up to 1,000 events for the current server process. Older Turns use saved Chat and Session evidence. Storage checks up to 20 recent distinct Chat Session checkpoints. The grant inspector covers managed Signal Link credentials and the grant check itself.

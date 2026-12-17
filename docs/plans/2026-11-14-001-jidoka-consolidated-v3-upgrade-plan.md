---
title: Jidoka consolidated Jido V3 upgrade plan (U5)
date: 2026-11-14
status: checkpoint-rebuild-checked
scope: jidoka
core_revision: 047bf746330a2fbe7c3b25c045552e0303c97eaf
initial_core_revision: 05723b96c6ead47dec04fe69b1c34ad62f999c54
---

# Jidoka consolidated Jido V3 upgrade plan (U5)

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

> Final update: The data-preserving checkpoint correction passed two clean
> default builds, strict restore, 544 tests, both target builds, and the final
> browser/tool check. See “Checkpoint compatibility correction” below. Earlier
> audit findings and authority limits remain as historical context.

## Result and authority

The source audit is complete. Full runtime implementation is **not ready**. The target
has replacements for most calls. However, it has no public explicit Hibernate
operation. Its checkpoint record format changes from 1 to 3. These facts need
coordinator decisions before implementation. U1–U4 must also supply checked
candidates before combined dependency resolution and final integration.

This assignment permits inspection and this plan only. It does not permit
implementation, dependency installation, manifest or lock changes, branch
changes, migrations, commits, pushes, PRs, releases, or external system changes.
No core change or stored-data semantic change is approved.

## Recorded baseline

Recorded before this plan was written:

| Item | Evidence |
| --- | --- |
| Repository | `/Users/mhostetler/Source/Jido/jidoka` |
| Origin | `git@github.com:mikehostetler/jidoka_v5.git` |
| Branch | `main` |
| HEAD | `8673d3aac6c6d2f6c0d07cae8d5219f0bbe26fde` |
| Local changes | None; `git status --short` had no output |
| Local origin/main | Same HEAD; no remote freshness claim |
| Recommended implementation baseline | New `migration/consolidated-jido-v3` branch from this exact Jidoka HEAD |
| Shared core target | `agentjido/jido`, `release/v3`, exact ref `05723b96c6ead47dec04fe69b1c34ad62f999c54` |
| Locked old core | `21d0dd4c4da2f9c096fbd1cec9ad1d22dce95e61` |

No branch was changed. `docs/ROLE.md` is absent. Read `AGENTS.md`, `CONCEPTS.md`,
`docs/architecture/module-boundaries.md`, `docs/architecture/onboarding.md`,
and the solution `separate-durable-actor-definitions-from-runtime-lifecycle.md`.
The solution contains old Actor and topology names. Use its authority rule,
not its obsolete module paths. Current code uses Agent and the Jido pool.
The boundary document also describes the Runtime-owned `AgentInput` conversion.
Preserve that current conversion; do not add another runtime layer.

Source inspection used GitHub CLI archives at the exact target and old locked
core refs. Temporary inspection copies are under `/tmp/jido-u5-target` and
`/tmp/jido-u5-old`. These copies are not dependencies or delivery sources.
No Mix command, compile, test, database operation, or install was run.

## Dependency and source changes

Change only Jidoka's `mix.exs`, its resolved `mix.lock`, affected application
calls, focused tests, and current documents. Upstream changes belong to U1–U4.

1. Replace the moving Jido branch selector with the exact shared ref. Keep one
   root source override for `:jido` while required consumers use compatible
   version requirements. Remove direct `:jido_ai`, `:jido_action`, and
   `:jido_signal`. Every transitive consumer must remove them too. An override
   cannot make duplicate core modules safe.
2. Repair local Chat path to `../jido_chat/jido_chat`. Repair Browser path to
   `../jido_adapters/jido_browser`. Both directories exist. These paths are for
   local candidate checks only; the final portable graph must use checked refs.
3. Select U1's Ash candidate from its audited `release/v3` baseline. The current
   Hex `ash_jido` beta.1 lock still requires split Action and Signal packages
   and Zoi 0.18.7. Keeping it is not a valid final graph.
4. Select U2 Chat, U1 Browser, U3 Connect/Harness, and U4 Workspace/Shell/VFS
   checked refs. Keep Connect's sparse path `apps/jido_connect`. Do not use the
   connector's old `mikehostetler/new_jido` source. Do not assume local main
   supplies the required release-branch contracts.
5. Resolve ReqLLM to the intersection with core `~> 1.30`; locked 1.29.0 fails
   that requirement. Jidoka directly calls ReqLLM, so declare `{:req_llm,
   "~> 1.30"}` as a direct dependency. Keep Zoi `~> 0.19.0` and remove fork
   sources from the active graph. Check the resulting Req, JSV, and LLMDB
   requirements; do not broadly update unrelated packages.
6. Remove the GitHub-main Runic override. Resolve core's Hex requirement
   `~> 0.1.0-alpha.13`. If a checked package requires a different source or an
   unavailable API, stop and return the exact conflict. Do not hide it with
   another moving override.
7. Replace Arbor MCP exact rc.6 with exact `2.0.0-rc.7`, subject to U3's checked
   result. The connector release requires rc.7. Jidoka owns an MCP caller,
   so retain a direct requirement. Test `JidokaOps.MCP` and its Connect catalog
   with the selected Arbor/JSV versions.

Local source locations: Ash `../jido_adapters/ash_jido`; Connect
`../jido_connect/jido_connect/apps/jido_connect`; Harness
`../jido_connect/jido_harness`; Workspace, Shell, and VFS under
`../jido_workspace/{jido_workspace,jido_shell,jido_vfs}`. Core must use an
isolated checkout of the exact target, not the older workspace checkout.

For local verification, record every candidate HEAD and diff. Use temporary
path declarations in an isolated Jidoka verification copy after implementation
is authorized. Do not deliver path overrides as the portable result. For
portable verification, use immutable Git refs available from the named
origins, preserve sparse selection, and resolve in a fresh checkout with no
sibling dependency paths. Candidate publication is not authorized here. If
refs are not remotely available, portable verification remains blocked.
Generate the lock with Mix; do not edit checksums by hand. Review all lock
changes, remove unused split entries, and prove the active graph with
`mix deps.tree`. Check compiled module providers as well as lock entries.

## API map and required files

Target paths in this section refer to the shared core revision above.

| Jidoka surface | Target contract and required work |
| --- | --- |
| `lib/jidoka/capabilities/codec.ex` | Replace `Jido.Authoring.encode_json/decode_json` with `Jido.Codec.encode_json/decode_json`, option `catalog:` in place of `registry:`; retain explicit `codec: Jido.Agent.Codec`. Direct map `encode/decode` is also available. Preserve the existing document unless a separate decision permits a change. |
| `capabilities/catalog.ex` | Replace `Jido.Authoring.Registry` with explicit `Jido.Catalog`. Use `from_targets/3` with trusted provider, `:jidoka`, and reference-to-target values. Keep Jidoka's typed capability map separately: target Catalog entries are structs with `id`, `vsn`, `target`, `provider`, `application`, with no `kind`. Do not read that map as the old typed tuple map. Preserve `fetch`, `list`, references, kind validation, and duplicate rejection in Jidoka. |
| `capabilities/codec.ex` operation projection | Replace typed `encode_reference(registry, kind, target)` with `Jido.Codec.Reference.encode(catalog, target)` after Jidoka checks kind. `authoring_contract/0` still exists on Action and Flow modules through `Jido.Instruction.Compiler`. Preserve operation IDs and versions. |
| `capabilities/catalog.ex` static validation | Use `Jido.Joi.validate_static/1`; target has no `Jido.Authoring.validate_static/1`. `Jido.Instruction.validate/1` and `Jido.Plugin.Normalizer.normalize_all/1` remain. |
| Browser catalog discovery and profiles | `__jido_authoring__/0` is obsolete. Target modules expose `__jido_catalog_manifest__/0` with entries that have no kind. Use U1's checked Browser API or explicit trusted registrations, then validate each kind in Jidoka. Do not scan arbitrary modules or change stable Browser references silently. |
| Agent document, selection, and lowering | `Agent.define`, `definition`, `instantiate`, `schema`, `set`, and pure `cmd` remain. Definition is `%Jido.Agent{id: nil, state: nil}`; instance has string ID and map state. Keep `agent_documents.ex`, `agent_selection.ex`, `agents/lowerer.ex`, `derived_agent.ex`, and `runtime/agent_input.ex` checks. Plugin contributions still use `id/provider/vsn/data` and `lower/2`. Test actual defaults and canonical JSON equality. |
| Topology suppression in Codec | Target Agent codec still emits `topology` and expects its fields. Keep rejection of public topology and remove only the empty codec topology. Prove round trips for existing Jidoka v1 fixtures before accepting any new canonical form. |
| `config/config.exs`, inference | Replace `config :jido_ai, inference_client: ...` with `config :jido, ai_inference_client: Jidoka.Inference`. Target `Jido.AI.InferenceClient.Selection.client!/1` reads that key. Context override remains `:jido_ai_inference_client`; do not rename it. Jidoka implements all 22 listed callback arities. Verify dispatch with a deterministic client and no paid calls. |
| ToolSource and Skills | `Jido.AI.ToolSource` keeps `list_tools/2`, `run_tool/3`, and context key `:jido_ai_tool_sources`. Keep that key in `agent_tool_sources.ex`; it is not an application name. Verify `skill_source.ex` tool schema, selected-skill denial, discovery/load, and portable source config. U3 owns connector ToolSource compatibility. |
| `lib/jidoka/runtime.ex`, Chat, test support | Replace `Jido.Agent.Ref` with `Jido.Agent.Address`; `agent_ref` becomes `Jido.agent_address(instance,id,opts)`. `use Jido` no longer generates lifecycle wrapper functions. Use explicit public instance calls inside Runtime; update `scripted_jido.ex` and all old wrapper test calls. |
| Runtime creation and restore | `start_agent_ref` is absent. Durable creation can use `Jido.create_agent/4` then `activate_agent/3`; restore uses `activate_agent/3`. Existing `start_agent/3` also remains. Select one path after the checkpoint decision; preserve create-versus-restore conflicts, lazy activation, readiness, and exact definition checks. For transient Chat rooms use `start_agent(instance,module,id: ...,partition: "chat",persistence: false,idle_policy: :stop)`. |
| Runtime observation | `Jido.agent` is absent. Resolve Address, then use `Jido.AgentServer.snapshot(pid,timeout).agent` inside Runtime. Handle errors and replacement races. `await_ready/2` remains. Removed `registry_name` and `agent_supervisor_name` are now internal `Jido.Instance.Names` functions. Use public runtime operations for availability; do not take a new dependency on internal names. |
| Runtime call result | `Jido.call` now returns `{:ok, %Jido.AgentServer.TurnResult{}}`, not Agent plus directives. Inspect terminal `status`, `durability`, `error`, and `reply`. A failed, uncertain, or timed-out Turn in an `:ok` tuple is not success. Use `reply.data` when present; preserve the existing state fallback through a checked snapshot where appropriate. Do not retry an accepted Turn. |
| Chat call result | `Runtime.chat_call`, `chat.ex`, and Chat tests expect Agent plus directives. Adapt these together using U2's checked room contract. TurnResult contains no Agent or directives. A later snapshot is not necessarily the snapshot of that Turn under concurrent input. Report a gap if a room message result cannot be obtained with the required correlation. |
| Explicit Hibernate | `hibernate_ref` and the public Hibernate operation are absent. `AgentServer.stop` returns a snapshot after quiescing; it does not state the old explicit Hibernate contract. Do not substitute stop or idle timeout without a decision and proof. See blocker B1. |
| Checkpoints | Keep `AshJido.Persistence.Adapter` and selected Repo through `storage/checkpoints.ex` and `checkpoints/record.ex`. `Persistence.load_agent_with_revision/4` and `save_agent/3` remain, including expected revision. The adapter behaviour is now `Jido.Persistence.Store`, not removed `Jido.Persistence.Adapter`. Update `test/support/failing_persistence_adapter.ex`. Verify exact byte/token CAS semantics with U1. See B2. |
| Durable schedules | `DeliveryAdapter.reconcile/2`, `schedule/3`, context, `next_occurrence/3`, and `occurrence_signal/5` remain. Replace `Scheduler.occurrence/1` with public `Scheduler.Occurrence.from_signal/1`. `validate_cron_state/2` is removed. Validate `%{cron: desired}` against the schema returned by public callback `Scheduler.state_spec/1` through `Jido.Joi.validate/2`, and map validation errors at Jidoka's boundary. Do not call private `CronRules.validate_state/2`. Prove lease, generation, occurrence IDs, and at-least-once delivery stay unchanged. |
| Onboarding Guide | `Jido.Agent.input_signal` is absent. Use `Jido.Signal.new(type,data,source: agent.signal_source)` for these trusted local inputs. Do not call private `Jido.Agent.DSL.input_signal`. Pure `Agent.cmd` still returns Agent and directives (plus a possible handoff result); it differs from AgentServer. Keep FSM, model choice, stable first Agent ID, and room handoff unchanged. |
| Sessions | `Jido.Thread.new/append`, `Jido.Thread.Entry.new/decode`, and `Jido.Session.from_thread` remain. Check `sessions/thread_codec.ex` with entry fixtures and Chat persistence tests. Do not treat runtime session state as a second durable chat history. |
| Actions, signals, and workbench | Consolidated Jido supplies `Jido.Action`, `Jido.Signal`, `Jido.Exec.run`, and reply directives. Verify action schemas, input normalization, execution timeout behaviour, and stream Signal payloads. `Exec.run` uses its own task supervisor in target source; the existing workbench `task_supervisor:` option needs a focused timeout/cleanup check, not an assumed contract. |
| Workspace, VFS, Harness, Connect, MCP | Keep Jidoka edges in `workspaces.ex`, `storage/filesystems.ex`, object-store VFS, `inference/detector.ex`, and `jidoka_ops/mcp`. Verify against U3/U4 candidates. No upstream source changes belong to U5. |

`CONCEPTS.md` must use Address after implementation. Update current README AI
and storage claims only with checked evidence. Do not rewrite historical plans.
Keep all AgentServer and lifecycle calls in `Jidoka.Runtime`. Keep one
`Jidoka.Jido` instance and its built-in pool. No Controller, Bus, second
runtime port, duplicate core module, or new checkpoint format is permitted.

## Blockers and decisions

- **B1 — Explicit Hibernate:** Current `Runtime.hibernate`, disable/update,
  and synchronization paths require checkpoint-and-stop with bounded failure
  behaviour. Target `lib/jido.ex` and `lib/jido/agent_server.ex` expose no
  public Hibernate operation. A public stop or quiesce is not proof of the
  same contract. Coordinator must obtain a supported core contract or approve
  a product behaviour change. U5 must not patch core or call Worker internals.
- **B2 — Stored checkpoint compatibility:** Old core `persistence/record.ex`
  uses `fmt: 1`. Target uses `fmt: 3`, `jido:agent:v3:` keys and `agent_rev`.
  Target persistence documentation explicitly rejects earlier record shapes.
  The current README says the checkpoint byte format does not change. That
  statement cannot hold for this target. Choose a separately approved stored
  data policy before implementation: a supported core upgrade path, or an
  explicit fresh-data boundary. Do not reset data, write a custom converter,
  or silently abandon old records. Test databases for later checks can be
  isolated without deciding production data policy.
- **B3 — Correlated Chat result:** U2 must confirm how to obtain the committed
  room response under TurnResult. Current Jidoka reads room state from the old
  call tuple. A separate latest snapshot can race with another accepted post.
  This is a contract question until a checked caller test proves the path.
- **B4 — Checked candidates and portable refs:** Await U1–U4, including Ash
  persistence Store callbacks, Browser catalog exports, Chat Runtime macro
  boundary exports, sparse Connect resolution, and package constraints.

The scheduler validation replacement is a proposed use of public callbacks;
its behaviour still needs a focused check. Canonical Agent JSON, Address map
storage, and checkpoint compatibility are separate checks. Ref and Address
both have version-1 maps with namespace, partition, and ID in inspected source.
This supports a type-only Chat binding change, but does not prove it. Preserve
stored `participant_ref` keys and round-trip existing binding fixtures.

## Unit order after decisions and authorization

1. Coordinator resolves B1/B2 and accepts U1–U4 checked returns.
2. Record immutable candidate refs; prepare local and portable source tables.
3. Change Jidoka manifest and resolve the graph. Reject split core applications
   before compilation. Review the minimal lock diff.
4. Migrate Catalog, Codec, definition fixtures, AI config, Skills, and Guide
   input Signals. Prove canonical v1 documents and public capability contracts.
5. Migrate Runtime Address, activation, snapshot, TurnResult, and checkpoint
   contracts. Prove lifecycle ownership and failure states.
6. Migrate Chat and schedules, then verify MCP, Workspace, Browser discovery,
   Harness detection, Sessions, and onboarding callers.
7. Compile and run focused checks in the target matrix; run final precommit
   gates only after the coordinator releases combined integration.
8. Repeat portable resolution and checks from immutable sources. Return all
   revisions, exit codes, test totals, graph evidence, diff, and limitations.

## Supported commands for the implementation phase

These are source-checked commands, **not executed results**. Before execution,
read task help (`mix help compile`, `mix help test`, `mix help deps.get`,
`mix help deps.tree`, `mix help precommit`). `mix.exs` requires Elixir `~> 1.19`.
Do not run `setup`, `ecto.reset`, or a production release for this audit.

Default development/test selects Desktop. Explicit Desktop and Server are
Mix targets, not Mix environments. Production without a target raises an
error. Do not use one shared `MIX_BUILD_PATH` for these builds.

```sh
mix deps.get
mix deps.tree
mix compile --warnings-as-errors
MIX_TARGET=desktop mix compile --warnings-as-errors
MIX_TARGET=server mix compile --warnings-as-errors
MIX_TARGET=desktop MIX_ENV=prod mix compile --warnings-as-errors
MIX_TARGET=server MIX_ENV=prod mix compile --warnings-as-errors
```

Use unique `MIX_TEST_PARTITION=_u5_v3` for future test data. Test configuration
uses `tmp/jidoka_test_u5_v3.sqlite3` on Desktop and database
`jidoka_test_u5_v3` on localhost PostgreSQL for Server. Server needs a local
PostgreSQL service and create-database rights. Desktop needs the selected
Sediment/SQLite native toolchain. Tests use `test/support` and Mimic. Do not
report missing services or native libraries as passed checks.

Focused commands, first on default, then with `MIX_TARGET=desktop` and
`MIX_TARGET=server` prefixes. Keep `MIX_TEST_PARTITION=_u5_v3` on each command:

```sh
MIX_TEST_PARTITION=_u5_v3 mix test test/jidoka/capabilities/codec_test.exs test/jidoka/capabilities/agent_documents_test.exs test/jidoka/library_test.exs test/jidoka/agents/lowerer_test.exs
MIX_TEST_PARTITION=_u5_v3 mix test test/jidoka/runtime_agent_input_test.exs test/jidoka/runtime_contract_test.exs test/jidoka/runtime_test.exs test/jidoka/runtime_lifecycle_test.exs test/jidoka/agent_pool_test.exs test/jidoka/agents/runtime_boundary_test.exs
MIX_TEST_PARTITION=_u5_v3 mix test test/jidoka/persistence_test.exs test/jidoka/ai_persistence_compatibility_test.exs test/jidoka/agents/store_contract_test.exs test/jidoka/agents/replay_test.exs test/jidoka/storage/schema_contract_test.exs
MIX_TEST_PARTITION=_u5_v3 mix test test/jidoka/agents/schedules_test.exs test/jidoka/chat_test.exs test/jidoka/sessions/thread_codec_test.exs test/jidoka/sessions/api_test.exs
MIX_TEST_PARTITION=_u5_v3 mix test test/jidoka/inference/contracts_test.exs test/jidoka/inference/configuration_test.exs test/jidoka/inference/executor_test.exs test/jidoka/onboarding/guide_agent_test.exs test/jidoka/onboarding_test.exs
MIX_TEST_PARTITION=_u5_v3 mix test test/jidoka/workspaces_test.exs test/jidoka/storage/filesystems_test.exs test/jidoka_ops/mcp/connect_catalog_test.exs test/jidoka_ops/mcp/handler_test.exs test/jidoka_ops/mcp_test.exs test/jidoka_ops/actions/signals_test.exs
```

Add focused cases to these files for target-specific failures. Cover terminal
TurnResult failures in `:ok` tuples, Address round trips, two concurrent room
posts, no implicit replay, schedule validation errors, CAS token conflicts,
create/restore distinction, readiness, and one-instance process ownership.
Use supervised test children and monitors. Do not add sleeps to tests.

Final required gates after focused checks and coordinator acceptance:

```sh
MIX_TEST_PARTITION=_u5_v3 mix precommit
MIX_TARGET=desktop MIX_TEST_PARTITION=_u5_v3 mix precommit
MIX_TARGET=server MIX_TEST_PARTITION=_u5_v3 mix precommit
```

The alias compiles with warnings as errors, unlocks unused dependencies,
formats, and runs tests. The test alias creates and migrates the selected test
database. This is a future mutating check. Use isolated data and inspect the
lock and formatting diff. Do not run it in this planning phase.

## Coverage limits and return contract

No application or upstream consumer was compiled or tested in this phase.
Affected Jidoka consumers include Agent CRUD/replay, runtime lifecycle and
Ingress delivery, workbench forms and model streams, onboarding, Chat bindings
and storage, Sessions, schedules, JidokaOps MCP, local inference discovery,
Workspace and object storage. Full precommit covers their test suites later;
focused checks alone do not prove all product flows.

U2 owns external Chat adapter coverage; U3 owns connector and Harness coverage;
U4 owns Shell/VFS coverage. Other ecosystem applications, channel adapters,
live providers, real browsers, live MCP servers, distributed nodes, packaged
Desktop launch, backup/restore on existing production data, assets, release
creation, and deployment remain untested. No ecosystem-wide claim is made.

Readiness: **audit complete; dependency and compile/API preparation can proceed
under a bounded coordinator assignment. Full runtime integration remains blocked
by B1/B2, B3 contract confirmation, and U1–U4 candidate gates**.

First safe implementation unit: change the AI application key to
`:jido, :ai_inference_client`, prepare exact core/candidate source declarations,
remove split dependencies, and repair Chat/Browser paths. Resolve only after
checked candidate inputs exist. Then migrate Catalog/Codec calls with strict
existing-document fixture checks. Do not reset data or substitute stop for
Hibernate in this unit. The later authorization permits local upgrades with no
commit or push, but this chat will wait for its bounded assignment. This local plan is the only intended
repository change. The parent Jido workspace chat owns the combined lock,
final integration gate, and any next authorization.

## Source references

- [Canonical coordinator plan](../../../docs/plans/2026-11-14-0821-jidoka-consolidated-v3-plan.md)
- [Jidoka manifest](../../mix.exs), [lock](../../mix.lock), [configuration](../../config/config.exs), [runtime configuration](../../config/runtime.exs)
- [Runtime](../../lib/jidoka/runtime.ex), [Catalog](../../lib/jidoka/capabilities/catalog.ex), [Codec](../../lib/jidoka/capabilities/codec.ex), [Chat](../../lib/jidoka/chat.ex)
- [Target core source](https://github.com/agentjido/jido/tree/05723b96c6ead47dec04fe69b1c34ad62f999c54)
- [Target public runtime](https://github.com/agentjido/jido/blob/05723b96c6ead47dec04fe69b1c34ad62f999c54/lib/jido.ex)
- [Target Codec](https://github.com/agentjido/jido/blob/05723b96c6ead47dec04fe69b1c34ad62f999c54/lib/jido/codec.ex)
- [Target persistence record](https://github.com/agentjido/jido/blob/05723b96c6ead47dec04fe69b1c34ad62f999c54/lib/jido/persistence/record.ex)
- [Old locked persistence record](https://github.com/agentjido/jido/blob/21d0dd4c4da2f9c096fbd1cec9ad1d22dce95e61/lib/jido/persistence/record.ex)

## Local implementation result

The coordinator authorized local source changes, dependency resolution, and
isolated checks after the original audit. No branch change, commit, push,
publication, production migration, reset, or existing-data conversion was done.
Jidoka remains on `main` at the recorded baseline with local changes.

The local graph uses the exact core ref above and sibling provider paths.
It removes the split Action, AI, and Signal dependencies and formatter imports.
Mix resolved ReqLLM 1.30.0, Runic 0.1.0-alpha.13, Zoi 0.19.0,
Arbor MCP 2.0.0-rc.7, and JSV 0.26.2. JSV remains an explicit checked override
because Arbor's declared requirement is 0.25.x. These sibling path sources
are local candidates, not a portable or published release graph.

Implemented changes:

- Use public Catalog and Codec APIs. Keep Jidoka capability kinds separate.
  Browser Action manifests are lists; Plugin manifests are maps. Check both.
- Use Address, explicit instance operations, public snapshots, and TurnResult.
  A call without a reply returns snapshot state only when Address, activation,
  and Agent revision match its accepted Turn. Otherwise return
  `committed_result_unavailable`. Never retry that accepted Turn.
- Preserve settled Hibernate through public quiesce, a durable snapshot and
  saved revision check, then public stop. Reject an open review within the
  time budget. A test proves the review survives activation loss and approval.
- Use Chat's correlated Posted reply. Preserve the version-1 participant map.
  Declare the Room update action non-atomic, consistent with its existing
  transaction and `atomic_upgrade?: false` path. Check both stores.
- Update scheduler validation and occurrence decoding, Signal Codec, UUID,
  inference configuration, and Joi state schemas. Preserve Zoi datetime fields.
- Keep one application Jido instance and lifecycle operations inside Runtime.
  Onboarding tests restart that same supervised instance between durable-table
  resets so resident recovery state cannot cross test database generations.

### Checked commands

All test commands used `MIX_TEST_PARTITION=_u5_v3`. Desktop used the isolated
SQLite test file. Server used PostgreSQL database `jidoka_test_u5_v3`.

| Check | Exit | Result |
| --- | --- | --- |
| `mix deps.get` | 0 | Resolved local candidate graph |
| `mix compile --force --warnings-as-errors` | 0 | Default target compiled |
| `MIX_TARGET=desktop mix compile --force --warnings-as-errors` | 0 | Final Desktop source compiled |
| `MIX_TARGET=server mix compile --force --warnings-as-errors` | 0 | Final Server source compiled |
| `mix precommit` | 0 | Final default/Desktop suite: 533 tests passed; compile, unused-lock cleanup, and format passed |
| Server focused tests: Agents, Runtime lifecycle, Persistence, Schedules, Chat | 0 | Final source: 66 tests passed, including all 9 Chat tests |
| Onboarding, AI persistence, and Persistence focused tests | 0 | 26 tests passed before final complete suite |
| `git diff --check` | 0 | No whitespace errors |

Logs are under `/tmp/jidoka-u5-*.log`. Default precommit printed migration-module
redefinition warnings, expected failure-injection messages, and wake cleanup
retry warnings. Server tests also printed asynchronous PostgreSQL sandbox
teardown errors. These diagnostics were not resolved by this migration.
Passing assertions do not establish clean background recovery teardown.

### Local provider evidence

These are baseline HEADs plus the providers' local candidate diffs, not
immutable delivery refs. Counts were recorded after all provider work completed.

| Provider | HEAD | Changed paths |
| --- | --- | --- |
| Core | `05723b96c6ead47dec04fe69b1c34ad62f999c54` | 0 |
| Ash | `0c522017e509a7eebb9d70c303bf0a44794701d9` | 16 |
| Browser | `af5348c0f3e6e23c0ee1f1371e4210240630d3e2` | 11 |
| Chat | `1cae095d67c5e0e0592ec801c1714fbdcac9fa57` | 50 |
| Connect | `f10cf3053466013f267f424a1a5dff36b6c18a74` | 6 |
| Harness | `20fe00f7e954b8634b5ca73fc8cb7ee55230de24` | 0 |
| Workspace | `30739d26b7e5732f3eeb3b241c1993fec62abeed` | 9 |
| Shell | `f2addc04ca620078f74885cb71f10a7cd29f763e` | 1 |
| VFS | `39a3b3ba4caa57546c6972062ca7f1e49d7eaad9` | 2 |

### Limits

The full Server precommit run was an extra check. It returned exit 2:
491 of 516 tests passed, with 25 failures. It ran before the final Room action
setting; the final Server boundary run then passed 66 tests. No baseline run
proves which full-suite failures existed before this migration. Most failing
checks expect Desktop authentication, onboarding, or release behavior. The
Audit check observed 2 records where it expected 1. Authentication and release
behavior remain outside this assignment. Exact failed checks from that run:

- `Jidoka.Release.MigratorTest`: schema checks reject a failed desktop integrity result
- `Jidoka.Release.AuditTest`: audit returns counts and digests without durable content
- `JidokaWeb.AuthenticationTest`: the desktop sign-in page uses only the local device
- `JidokaWeb.AuthenticationTest`: the password registration endpoint is closed on the local device
- `JidokaWeb.AuthenticationTest`: a loopback local claim creates the owner and returns to onboarding
- `JidokaWeb.AuthenticationTest`: an existing owner can restore a session from the local device
- `JidokaWeb.AuthenticationTest`: a loopback local claim opens provider setup when no model was found
- `JidokaWeb.AuthenticationTest`: the local sign-in page does not expose configured development credentials
- `Jidoka.Release.CommandsTest`: release restore reports the stopped-application requirement
- `Jidoka.Release.CommandsTest`: release audit prints a redacted JSON manifest
- `Jidoka.Release.CommandsTest`: release migration and schema commands print JSON results
- `Jidoka.Release.CommandsTest`: release backup creates a validated file in the test data root
- `JidokaWeb.OnboardingLiveTest`: resumes a scan that was interrupted after the guide started
- `JidokaWeb.OnboardingLiveTest`: rebuilds all model choices after an unconfirmed remount
- `JidokaWeb.OnboardingLiveTest`: paces the scan result and next action as separate Agent messages
- `JidokaWeb.OnboardingLiveTest`: chooses another local model from the final model picker
- `JidokaWeb.OnboardingLiveTest`: starts the default guide and runs an honest async scan
- `JidokaWeb.OnboardingLiveTest`: shows a stable scan error and retries without losing the agent name
- `JidokaWeb.OnboardingLiveTest`: shows sanitized findings and never renders raw scan output
- `JidokaWeb.OnboardingLiveTest`: confirms one model and shows the local owner claim
- `JidokaWeb.OnboardingLiveTest`: shows the normalized model recommendation before owner registration
- `JidokaWeb.OnboardingLiveTest`: shows the no-model path when the scan finds no compatible LLM
- `JidokaWeb.OnboardingLiveTest`: does not verify an ownerless provisioning state before the local claim
- `JidokaWeb.OnboardingLiveTest`: starts with one clear action and no setup ceremony
- `JidokaWeb.OnboardingLiveTest`: holds the scan scene long enough to show the discovery sequence

Existing installations still need an approved format-1 checkpoint data policy.
No conversion was attempted. Open-review Hibernate still needs a public core
wait-passivation contract. Local path dependencies still need immutable
published source selection before portable delivery. These limits are not
resolved by successful local compilation or the Desktop precommit result.

## Browser onboarding follow-up

The user then requested a running Desktop instance on port 4002 and an actual
onboarding check. The coordinator started it with the separate data home
`tmp/onboarding-v3-4002`. This follow-up did not stop that server, reset its
records, or change the earlier existing-data policy.

The browser check found three defects and led to these local fixes:

1. Installed Ollama tags were listed by discovery but rejected by catalog-only
   model validation. `Inference.LocalModels` now checks `/api/show` for actual
   completion and tool capabilities. Probe and model-role selection accept
   that checked local model. Runtime request translation builds an inline
   ReqLLM model while the saved Agent retains its concrete string tag.
2. The inherited bare Ollama base URL produced a 404 for generation. The inline
   model explicitly selects the OpenAI-compatible `/v1` endpoint. A real request
   through Jidoka returned `OK`; the unmodified default probe returned `:ok`.
   An owner can use the visible “Scan local models again” button after changing
   provider, without removing the owner or resetting onboarding.
3. Structured content parts were shown as raw JSON in the workbench, and Chat
   joined thinking text into visible replies. `Sessions.visible_text/1` now
   selects only typed text parts. Chat and workbench share this projection.
   The stored structured inference payload is preserved. Regression checks
   cover string and atom keys, durable messages, Chat, and workbench rendering.

The coordinator reported these actual browser results on 2026-11-14:

- Selected installed `ollama:lfm3:latest`, whose server metadata reports
  completion, tools, and thinking capabilities. No model-name inference was
  used as evidence of tool support.
- Completed the default probe, first Agent provisioning, permanent onboarding
  room handoff, and Finish setup.
- Opened `/agents` with the first Agent available. Opening `/` after completion
  redirected to `/agents`.
- Asked what 2 plus 2 is. The live Agent called `add(left: 2, right: 2)`, obtained
  4, and answered successfully.
- After the rendering fix and browser reload, stored welcome and answer text
  displayed without raw content JSON or thinking text.
- Asked the Agent to use the add tool for 7 and 5. The live call
  `add(left: 7, right: 5)` returned 12, and the visible answer was `12`.
- The coordinator observed the server listening at `127.0.0.1:4002`. It remains
  running for the user.

Final follow-up checks used the separate `_u5_v3` test partition:

| Check | Exit | Result |
| --- | --- | --- |
| Inference and onboarding focused tests | 0 | 34 tests passed before the final persistence regression |
| Content projection, Chat, and workbench focused tests | 0 | 28 tests passed |
| `mix precommit` | 0 | 539 tests passed, including all new regressions |
| `MIX_TARGET=desktop mix compile --warnings-as-errors` | 0 | Compiled |
| `MIX_TARGET=server mix compile --warnings-as-errors` | 0 | Compiled |
| `git diff --check` | 0 | No whitespace errors |

Final logs are `/tmp/jidoka-local-model-precommit.log`,
`/tmp/jidoka-visible-text-tests.log`, `/tmp/jidoka-local-model-smoke.log`,
`/tmp/jidoka-local-probe.log`, and `/tmp/jidoka-local-*-compile.log`.
The earlier full Server suite and checkpoint/Hibernate limits still apply.
No commit or push was made.

## Portable Git delivery

The user authorized commit and push to `release/v3`. The original checkout
moved from its unchanged `main` baseline to this new branch without discarding
changes. Commit `f51b870` records the checked migration. The dependency follow-up
replaces all eight sibling source paths with these published immutable refs:

| Dependency | GitHub repository | Revision |
| --- | --- | --- |
| Jido | `agentjido/jido` | `05723b96c6ead47dec04fe69b1c34ad62f999c54` |
| AshJido | `agentjido/ash_jido` | `081eb345a865e914d54ec11c15ed7daa8a0d3cde` |
| Browser | `agentjido/jido_browser` | `00b9a096a7e622a04b35fd4adad6788266211fd9` |
| Chat | `agentjido/jido_chat` | `7652b6d74c4fc8170149ae1cfd08f981cfb1ea27` |
| Connect | `agentjido/jido_connect` | `17bd51aab9af98a898ac7185994cfdb4a7dbb92f` |
| Harness | `agentjido/jido_harness` | `20fe00f7e954b8634b5ca73fc8cb7ee55230de24` |
| Shell | `agentjido/jido_shell` | `f2addc04ca620078f74885cb71f10a7cd29f763e` |
| VFS | `agentjido/jido_vfs` | `eba18f591b66a88efab4aacfd7cd50ab2475efee` |
| Workspace | `agentjido/jido_workspace` | `d52101451a9d74e61729d994978d9e8bc62758d3` |

Connect retains `sparse: "apps/jido_connect"`. Each provider and core has an
explicit root override. Mix generated the new lock without changing the
checked Hex package versions. No split Action, Signal, or AI application is
active. Earlier statements that portable refs were unavailable describe the
initial audit and are superseded by this checked source table.

A separate Git clone at `/tmp/jidoka-v3-portable` fetched all sources from
GitHub. It had no sibling dependency sources or copied build artifacts. It
used a new `_u5_portable` test database partition. All these checks passed:

| Check | Exit | Result |
| --- | --- | --- |
| `mix deps.get` | 0 | All immutable Git sources resolved |
| `mix deps.tree` | 0 | Active source graph recorded |
| `mix precommit` | 0 | 539 tests passed from fresh sources |
| `MIX_TARGET=desktop mix compile --warnings-as-errors` | 0 | Fresh Desktop build passed |
| `MIX_TARGET=server mix compile --warnings-as-errors` | 0 | Fresh Server build passed |
| Module ownership check | 0 | Agent, Action, Signal, and AI ToolSource have exactly one owner: `:jido` |
| `git diff --check` | 0 | No whitespace errors |

Logs are `/tmp/jidoka-portable-{deps,tree,precommit,desktop,server,ownership}.log`.
The final integration preserves `tmp/onboarding-v3-4002` and restarts the
Desktop server on port 4002. It does not rerun onboarding or reset data.
The earlier wider Server suite failures, old-format checkpoint data policy,
open-review Hibernate limit, and background teardown diagnostics still apply.

### Delivery restart and provider CI limits

The original server command uses the host default target, with Desktop storage:

```sh
PORT=4002 JIDO_HOME=/Users/mhostetler/Source/Jido/jidoka/tmp/onboarding-v3-4002 mix phx.server
```

Changing this command to `MIX_TARGET=desktop` selected a different compiled
artifact under `_build/desktop_dev`. Its startup correctly failed the saved
checkpoint code-reference check for `Jido.AI.Reasoning.ReAct`. This was current
format 3 data, created against the exact target core revision. It was not an
old-format conversion failure. The core source was unchanged and clean. The
old and new ReAct modules had different schema property list order from
`Joi.object` / `Zoi.object`, and different BEAM fingerprints. The saved record
was not edited. No upgrade Action ran, and no validation check was disabled.

The original default-target artifact under `_build/dev` retained the matching
code fingerprint. It started successfully against the same home after the
portable dependency fetch. A second same-target restart also passed and left the server listening on
`127.0.0.1:4002` with the same saved data.
This does not prove checkpoint portability between separately compiled
artifacts. The independently clean Desktop and Server builds prove compilation;
they do not resolve this cross-artifact checkpoint limit. Diagnostic logs are
`/tmp/jidoka-startup-diagnostic.log`, `/tmp/jidoka-delivery-server.log`, and
`/tmp/jidoka-delivery-server-restart.log`.

Provider CI limits reported by the release coordinator remain visible:

- Browser and Chat compile, tests, and quality checks pass. Their Hex package
  dry runs fail because the required core dependency uses Git.
- AshJido compile, all four test jobs, and code quality pass. Its dependency
  audit fails on unchanged Ash 3.37.0 advisories CVE-2026-96581 and
  CVE-2026-114214.

The delivery does not change provider revisions, weaken these checks, or
expand into an Ash dependency upgrade.

The coordinator's final browser check passed after both restarts. The owner
remained signed in. The Agent and all earlier chat messages remained available.
The root route redirected to `/agents`. A new `add(left: 9, right: 6)` tool call
returned 15, and the visible answer was `15`, with no reasoning text. The
server remains running on port 4002 with the original onboarding home.

The original checkout also passed a final `MIX_TEST_PARTITION=_u5_portable mix
precommit`: exit 0, 539 tests passed. Its log is
`/tmp/jidoka-delivery-precommit.log`. The expected failure-path test logs and
background wake cleanup warnings remain visible. The final source graph and
server data were not changed by these tests.

## Checkpoint compatibility correction

The user requested a data-preserving clean-rebuild fix after the delivery
above. Core commit `047bf746330a2fbe7c3b25c045552e0303c97eaf` makes Joi object
and struct field order deterministic. It keeps the strict snapshot code
fingerprint check. The core coordinator reported full `mix test.ci`,
`mix quality`, and the GitHub CI run passing:
[core CI](https://github.com/agentjido/jido/actions/runs/43612567389).

The original and new ReAct schemas compare equal when only object schema
field lists are canonicalized. Ordered routes, effects, defaults, and all
other definition values are retained. The old ReAct fingerprint was
`2e49fd2e25bbfc6f0c9bd89c4b0f2370`. The first clean fixed build produced
`e8b9a7b4ae56b9f7824aa8489cb66ec8`.

### One-time explicit migration

A complete stopped-home backup was made at
`/private/tmp/jidoka-checkpoint-compat-backup/home`. Its SQLite integrity check
passed. The original verified artifact loaded both saved checkpoints through
normal strict Jido restore before any rebuild. A protected export retained
the exact Agent state, definitions, identities, durable and Agent revisions,
and completed turn metadata. All 20 database table digests remained unchanged
after export and proposal generation.

The offline operator tool is
`scripts/2026-11-14-checkpoint-rebuild.exs`; its procedure is in
`docs/operations/checkpoint-rebuild-2026-11-14.md`. It is not an application
Runtime API or an automatic startup migration. It uses public Jido load and
save operations. It does not edit database checkpoint bytes or replace a
snapshot fingerprint manifest. It accepts only the exact old and fixed core
revisions and the two known checkpoint identities.

The coordinator independently checked and accepted proposal digest
`8737ec6f6dc8b0f42cc09f04a3f398a57dad569ae57585e60e81b90b56783077`.
Only the product checkpoint's `Jido.AI.Reasoning.ReAct` code reference changed.
The Chat checkpoint had no changed code reference. Both complete trusted
definitions passed comparison with only schema object field order normalized.
Both candidate states were exactly equal to the verified original states.

| Checkpoint | Partition | Durable revision | Agent revision | Exact state SHA-256 |
| --- | --- | --- | --- | --- |
| `jido` | none | 8 → 9 | 4 unchanged | `1e9237833b7f3b320ff2eaa7822581ccf5e79ef2943b2ededeb7e6514a3d2702` |
| `room_onboarding` | `chat` | 10 → 11 | 5 unchanged | `558f1c8594010043d669196aa5fc20aa686f9ac34f3dbcf587fddd8c1a66085d` |

The accepted apply used compare-and-swap for both saves. Immediate strict
restore passed with exact state, identity, definition version, Agent revision,
and settled turn metadata. SQLite integrity passed afterward. Only
`jido_persistence_records` changed; all other 19 table contents remained
exactly equal to the original backup. There was no reset or new onboarding.

The first build used no existing `_build/dev` artifact and passed compilation
with warnings as errors. Its same-home server startup passed on port 4002.
That startup had no browser interaction or live tool turn. After stopping it,
read-only strict verification passed with durable revisions 9 and 11 and Agent
revisions 4 and 5. Startup made no checkpoint revision or state change. No
second migration was used. Logs are `/tmp/jidoka-rebuild-{export,plan,apply,clean-a,startup-a,verify-a}.log`.

### Final provider graph

All final provider Git revisions were fetched and their actual checkout HEADs
were checked against these pins. Connect retains its sparse application path.

| Dependency | Final revision |
| --- | --- |
| Jido | `047bf746330a2fbe7c3b25c045552e0303c97eaf` |
| AshJido | `ae6ebdfadad0676ce5047a6b8aa580cd66ad7012` |
| Browser | `44737d26440b9ab1a2e12690aa15e60ca7bd1103` |
| Chat | `5c211eb5c4b4152ec43b558c02226f57a2de61f9` |
| Connect | `c8e12b724a8f6c045715a633fe3c7d01404720d9` |
| Harness | `20fe00f7e954b8634b5ca73fc8cb7ee55230de24` |
| Shell | `f2addc04ca620078f74885cb71f10a7cd29f763e` |
| VFS | `eba18f591b66a88efab4aacfd7cd50ab2475efee` |
| Workspace | `93ad3c84a3bec7bbfcc6807132c3aecc851eed5c` |

The full Server suite limits and provider package/audit limits recorded above
remain separate from this checkpoint correction. Clean rebuilds at arbitrary
source roots or compiler versions still need their own strict compatibility
check; this procedure does not claim that all such artifacts are compatible.

### Second clean build and final graph checks

The second build also started without any `_build/dev` artifact. It used the
final functional provider revisions and four BEAM schedulers. The first clean
build used 36 schedulers. Both builds produced the same ReAct fingerprint:
`e8b9a7b4ae56b9f7824aa8489cb66ec8`. The second build passed compilation with
warnings as errors. Strict restore then passed with the same original state
hashes, durable revisions 9 and 11, Agent revisions 4 and 5, and exact completed
turn metadata. There was no second migration.

A final Chat follow-up to `5c211eb5c4b4152ec43b558c02226f57a2de61f9` changed
only a test synchronization wait and result documentation. The coordinator
checked that it changed no runtime or dependency source. After this final pin
and incremental compilation, strict restore passed again with exact state and
metadata. The final `mix precommit` passed all 544 tests. Logs are:

- `/tmp/jidoka-rebuild-clean-b.log`
- `/tmp/jidoka-rebuild-verify-b.log`
- `/tmp/jidoka-rebuild-verify-final.log`
- `/tmp/jidoka-rebuild-precommit-final.log`

Before any new live tool turn, all 19 non-checkpoint tables remained exactly
equal to the original backup. Exactly the two known Agent checkpoint records
changed; all other Jido persistence records were unchanged. SQLite integrity
passed. The protected backup, original matching artifact, export, and accepted
proposal are retained for rollback.

Final provider CI evidence reported by the coordinator:

- [Chat](https://github.com/agentjido/jido_chat/actions/runs/43613963208): all four supported test matrix jobs pass. Only the known Hex dry run fails.
- [Browser](https://github.com/agentjido/jido_browser/actions/runs/43613000295): all four test jobs and smoke pass. Only the known Hex dry run fails.
- [AshJido](https://github.com/agentjido/ash_jido/actions/runs/43613128287): all four test jobs, compile, and other quality checks pass. The unchanged dependency audit fails.
- Core and Connect CI pass. The tested Connect implementation pin remains `c8e12b724a8f6c045715a633fe3c7d01404720d9`; a later documentation-only branch head is not required by this consumer.

Final compile and ownership gates passed on the exact pinned graph:

| Check | Result |
| --- | --- |
| Final default `mix precommit` | 544 tests passed, exit 0 |
| `MIX_TARGET=desktop mix compile --warnings-as-errors` | Exit 0 |
| `MIX_TARGET=server mix compile --warnings-as-errors` | Exit 0 |
| Root default module ownership check, no compile or application start | Core `047bf746`; no active split Action, Signal, or AI app; unique `:jido` owner for Agent, Action, Signal, and AI ToolSource |
| `git diff --check` | Passed |

The target build logs are `/tmp/jidoka-rebuild-desktop-final.log` and
`/tmp/jidoka-rebuild-server-final.log`. The normal default artifact remains the
final runtime artifact. The wider Server suite was not repeated; its earlier
recorded limits still apply.

### Final browser acceptance and cleanup

The coordinator checked the final default server on port 4002 after both clean
builds. The owner `OnboardingTest` remained signed in. All earlier conversation
entries and tool results `4`, `12`, and `15` remained visible. The original six
Customer Operations rows remained visible. The root URL redirected to
`/agents`, with onboarding complete.

A new live `add(11, 13)` tool call returned `24` with a plain visible reply.
A full browser reload retained `24` and all prior history. This intentional new
turn advances live state and transcript metadata. The original proposal's
exact old-state verification must not be applied again or used to roll back
that new turn. The final browser proof is retained at
`/Users/mhostetler/Source/Jido/docs/plans/archive/2026-11-14-core-checkpoint/jidoka-final-browser.jpg`.

The server remains running with the active onboarding home and normal new
`_build/dev` artifact. A later optional direct SQLite read was blocked by the
live database lock; the server was left running. SQLite integrity and exact
state/table preservation had already passed before the live turn, and the
coordinator verified prior history again through the application afterward.

The task-only `/tmp/jidoka-v3-portable` clone and redundant first clean build
were removed after preserving this evidence. The complete rollback home,
original matching artifact, verified export, and accepted proposal remain in
`/private/tmp/jidoka-checkpoint-compat-backup`. The original project checkout,
active build, active home, and unrelated files remain in place.

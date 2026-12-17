# Agent definition hard cut

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Scope

Rebuild Agent authoring, capability discovery, and definition storage with
the public Jido v3 contracts. Move the old source to `bkp`. Use a fresh
Agent schema and discard the old definitions. Disconnect the old runtime
entry points and startup workers. Jidoka Ops is outside this work.

## Public contract

| Call | Result |
| --- | --- |
| `agent_authoring_options/0,1` | Searchable catalog page with a stable next offset |
| `capabilities/0`, `capability/1`, `capability_readiness/1` | Public capability metadata and dependency status |
| `actions/0`, `test_action/3` | Action contracts and a bounded workbench run for an approved Action |
| `preview_agent_definition/1` | Canonical draft, change paths, effective capabilities, and base version |
| `create_agent/1` | First revision of a validated document |
| `get_agent_definition/1`, `list_agent_definitions/0` | Current revision for each Agent |
| `revise_agent/3` | Replacement document with an expected stream version |
| `agent_definition_history/1` | Revision history in version order |
| `restore_agent/3` | New revision from a historical document, with source version |

Preview accepts `{:new, fields}`, `{:edit, id, changes}`, and
`{:document, document}`. Fields use string keys. A new definition needs an
ID. A trusted package template is optional. See the
[capability catalog](../architecture/capabilities.md) for authoring examples.

## Implementation and checks

1. Verify both original source trees and their root modules under `bkp`.
2. Add the trusted catalog and canonical Jido v3 authoring path. Verify
   discovery, paging, and one saved definition with Chat, AI, and Connect.
3. Add the revision table to SQLite and PostgreSQL. Verify create, read,
   concurrent edits, history, restore, and database constraints.
4. Check that the application starts with definition authoring. Verify
   browser edits through the public facade. Verify that setup leaves the
   list of definitions empty.
5. Run the desktop precommit suite and run the public definition tests
   on a temporary PostgreSQL database.

## Verification

- SQLite `mix precommit` passed 260 tests. The tests include a combined
  AI, Chat, and Connect definition, competing revisions, restore, and a
  Workbench form submission.
- PostgreSQL applied all eight migrations to a temporary database. The
  focused definition and schema suite passed 18 checks.
- The original Agent and Capability folders and their root modules are
  under `bkp`. Disconnected integrations and their tests are under
  `bkp/disconnected`.

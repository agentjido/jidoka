# Compile-time module boundaries

Jidoka uses the `boundary` compiler to check calls between product contexts.
Each first-tier `Jidoka.*` namespace has a boundary. The root module is the
normal public API for that namespace.

## Dependency direction

Foundation boundaries do not depend on product contexts:

- `Capabilities`, `Mailer`, `Repo`, and `Vault` have no Jidoka context
  dependencies.
- `Authentication` depends on `Vault` for its token signing key.
- `Storage` can depend on `Repo` and `Vault`.

Platform boundaries have this direction:

- `Jido` depends on `Storage`.
- `Runtime` depends on `Jido`.
- `Workspaces` depends on `Storage`.

Product contexts have these allowed dependencies:

- `Accounts` -> `Authentication`, `Repo`, `Storage`
- `Agents` -> `Capabilities`, `Jido`, `Repo`, `Runtime`, `Storage`
- `Chat` -> `Agents`, `Jido`, `Repo`, `Sessions`, `Storage`
- `Inference` -> `Repo`, `Settings`, `Storage`, `Vault`
- `Ingress` -> `Agents`, `Repo`, `Storage`
- `Runs` -> `Agents`, `Jido`, `Repo`, `Storage`
- `Sessions` -> `Agents`, `Repo`, `Storage`
- `Settings` -> `Repo`, `Storage`

Workflow boundaries can compose public context APIs:

- `Onboarding` can use public `Accounts`, `Agents`, `Authentication`,
  `Capabilities`, `Chat`, and `Inference` APIs. It also owns one stored resource.
- `Release`, `Startup`, and `System` can coordinate lower boundaries through
  narrow public operations. They must not call another context's `Store`,
  `Domain`, adapter, client implementation, or codec.
- `Jidoka.Application` is a top-level composition boundary. It can start only
  exported OTP children and framework surfaces.

`Jidoka`, `JidokaOps`, and `JidokaWeb` are product surfaces. They can use public
context roots and explicit public value types. `JidokaOps` owns the curated
machine-operation catalog and its MCP and Jido Action adapters. `JidokaWeb` can
use the exported MCP bearer-auth Plug because Phoenix requires that concrete
module.

`JidokaOps` depends on `Jidoka`. `Jidoka` must not depend on `JidokaOps`.
Connect an operation to the core capability library only through a later
provider contract that keeps this dependency direction.

## Export rules

A boundary always exports its root. Add another export only for one of these
reasons:

- It is a public value type.
- `Jidoka.Capabilities.Manifest` is the public typed value for trusted Catalog
  metadata. Executable targets stay behind the `Capabilities` API.
- A framework requires the concrete resource module. Current examples are the
  account resources and `Jidoka.Sessions.Session`.
- It is an infrastructure contract, such as `Jidoka.Storage.Database.Resource`
  or one of the selected Repo modules.
- It is an OTP child that `Jidoka.Application` must start.

Do not export `Store`, `Domain`, adapter, client implementation, or codec
modules. Do not use `exports: :all`, broad dependency lists, or `dirty_xrefs`
to make a finding disappear. Add a public operation or move ownership instead.

`Jidoka.Vault` keeps the version 1 authenticated-data label
`jidoka/provider-credential/v1`. This label is part of ciphertext compatibility.
A future neutral label needs a new ciphertext version and a compatible decrypt
path.

## Composition and lifecycle rules

- `Jidoka.Runtime.AgentInput` is the Runtime-owned lifecycle input. `Agents`
  converts its derived value before it calls Runtime.
- `Jidoka.Agents.Operation` is the public durable operation value. `Agents`
  stores it before submission. `Runtime` contains all `Jido.AgentServer`
  handles and returns only process-neutral status and result maps.
- `Jidoka.Agents.BotBuilder` validates exact Catalog selections and uses the
  public `Agents` commands. Phoenix calls it only through the public `Jidoka`
  API. It does not call Store or Runtime.
- `Jidoka.Ingress.DeliveryCoordinator` owns automatic Inbox polling and
  supervised delivery tasks. Delivery calls only the public `Agents` operation
  API. The Inbox Store continues to own claims and settlement.
- `Jidoka.Runs` owns product background run identity, status, and outcome
  publication. Jido Durable owns each Flow continuation and execution result.
  Jidoka stores only the opaque Jido run identity.
- Agent archive does not call Ingress. The database foreign key deletes an
  Inbox when its Agent projection is removed. Projection rebuild updates rows
  in place, so it does not delete active Inboxes.
- Agent archive deletes durable schedules in the same Ash transaction as the
  archive event and projection. Schedules do not use a cascading foreign key
  because the Agent table is a rebuildable projection.
- Permanent Agent deletion is a separate public `Jidoka` workflow. `Agents`
  owns the saved deletion state and tombstone. The workflow pauses Ingress,
  rejects deletion while a claim, Agent operation, or durable run is active,
  confirms native Jido deletion, then removes Ingress, Chat, Session, Run, and
  Agent-owned records in that order. A retry resumes from the saved state.
- Settings accepts a stable user ID. It does not accept an Accounts request
  scope.
- Release audit uses the redacted `Jidoka.Agents.audit_snapshot/0` port.
- Onboarding appends Chat history through `Jidoka.Chat.append_messages/3`.
- Chat decodes portable Session entries through `Jidoka.Sessions.message_delta/1`.

## Add a boundary

1. Put the public API in the namespace root.
2. Add `use Boundary` to the root with the smallest direct `deps` list.
3. Add only required explicit exports.
4. If a framework needs a concrete module, add a short comment at that export
   or at the call site.
5. Add the new root and required public values to the `Jidoka` surface exports
   only when Web, JidokaOps, or another top-level surface needs them.
6. Run `mix format`, `mix compile --force --warnings-as-errors`, and
   `mix precommit`.

Test support uses ignored top-level boundaries, including `JidokaTest`. These
boundaries cannot change the product dependency map.

## Known external finding

The local path dependency `jido_chat` exports `Jido.Chat.Runtime.Room` but its
public macro expands to its private `Jido.Chat.Runtime.Room.Plugin` modules.
Boundary reports four warnings when it compiles `Jidoka.Chat.LocalRoom` in a
test or incremental compile. Jidoka has no `dirty_xrefs` or broad export for
this finding. The fix belongs in `jido_chat`: its Runtime boundary must export
the modules that its public Room macro emits.

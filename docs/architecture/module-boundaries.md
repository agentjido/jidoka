# Compile-time module boundaries

Jidoka uses the `boundary` compiler to check calls between product contexts.
Each first-tier `Jidoka.*` namespace has a boundary. The root module is the
normal public API for that namespace.

## Dependency direction

Foundation boundaries do not depend on product contexts:

- `Mailer`, `Repo`, and `Vault` have no Jidoka context dependencies.
- `Authentication` depends on `Vault` for its token signing key.
- `Storage` can depend on `Repo` and `Vault`.

Platform boundaries have this direction:

- `Jido` depends on `Storage`.
- `Workspaces` depends on `Storage`.

Product contexts have these allowed dependencies:

- `Accounts` -> `Authentication`, `Repo`, `Storage`
- `Agents` -> `Repo`, `Storage`
- `Chat` -> `Repo`, `Runtime`, `Storage`
- `Inference` -> `Repo`, `Settings`, `Storage`, `Vault`
- `Runtime` -> `Agents`, `Jido`, `Repo`, `Storage`
- `Settings` -> `Repo`, `Storage`

Workflow boundaries can compose public context APIs:

- `Onboarding` verifies owner access and model configuration through the
  public Accounts, Authentication, Inference, and Settings APIs.
- `Release`, `Startup`, and `System` can coordinate lower boundaries through
  narrow public operations. They must not call another context's `Store`,
  `Domain`, adapter, client implementation, or codec.
- `Jidoka.Application` is a top-level composition boundary. It can start only
  exported OTP children and framework surfaces.
- `JidokaLink` is a top-level client boundary. The contract suite in
  `test/jidoka_link` acts as a client of `JidokaLink`.
  Register each feature explicitly in the Link catalog. Keep its operation
  declarations, Joi schemas, handlers, and response maps in the feature
  module under `lib/jidoka_link/operations`. A published declaration fixes
  the operation ID, Signal version, target field, and optional Elixir
  selector and argument fields. The declaration creates the Jido Signal
  definition used to validate requests and describe the operation in search.
- Keep one Elixir facade function per feature and call it with an operation
  selector. For example, `JidokaLink.agents(context, {:get, id})` uses the
  published Agent declaration to build a Signal. Add a declaration and a
  handler in the feature module when you add an operation to an existing
  feature. The facade calls `JidokaLink.handle/2` for each request. Published
  operations check caller grants. Local operations declare their selector and
  argument count, accept Elixir values, and run in the calling process. The
  facade supplies the in-process context separately from the Signal.
- Configure Signal middleware with `:jidoka, :link_middleware` in
  `config/config.exs`. Each module implements `call(direction, signal)` and
  returns a Signal. Link runs the list in order for each inbound Signal and
  each outbound reply. Use an empty list to disable middleware. The default
  middleware logs only operation IDs, Signal IDs, reply types, and reply
  correlation at debug level.

`JidokaWeb` declares `JidokaLink` as its only application boundary dependency.
Client boundaries depend on `JidokaLink` for backend access. The compiler
checks Web calls and aliases against the declared dependencies.
`JidokaLink.BrowserAuth` provides the Phoenix authentication hooks and keeps
the account resource inside the Link boundary. Browser password forms send
their submissions to this adapter. Link calls the public backend APIs.
Definition modules and storage stay in the `Agents` context.
Runtime loads the exact saved revision through `Agents.load_definition/2`.
Runtime owns the Inbox and Session resources, delivery, and instance lifecycle.
The Inbox item ID is also the Jido Turn ID. Runtime saves the receipt and any
Session changes in one transaction before it acknowledges the retained Jido
result.

## Export rules

A boundary always exports its root. Add another export only for one of these
reasons:

- It is a public value type.
- Capability metadata leaves `Agents` as JSON values. Executable targets stay
  inside the trusted catalog.
- A framework requires the concrete resource module. Current examples are the
  account resources and `Jidoka.Runtime.Sessions.Session`. Chat uses the Session
  export for its Ash relationship.
- A framework requires a public entry point, such as the Link plug that
  handles authentication routes.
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

## Inference

- The `Jidoka.Inference` root lists catalog models, manages model aliases
  and provider keys, verifies models, and reads usage. Startup uses
  `sync_credentials/0` to load stored keys. ReqLLM adapter declarations supply
  the provider key list. Jidoka imports a shared environment variable once.
- `Jidoka.Inference.scan/1` returns local server status, findings, model choices,
  and a recommendation. Settings calls the public `Jidoka` API for a local
  inventory refresh. Onboarding uses the full scan, which also checks
  harnesses and lists available models with known capabilities. Discovery uses
  the ReqLLM provider base URL and adds capability data from unlisted Ollama
  models when available. The caller can filter models for a specific use.
- Model aliases are Settings values under `models.<alias>`. The full scan
  prefers available models with an alias. It uses catalog order to choose
  between matching models or to choose a model when no alias matches.
- Jido selects `Jidoka.Inference.Client` through application configuration.
  The client calls ReqLLM for local and hosted models and records request
  outcomes in the selected database. Usage records contain the model, status,
  duration, and available token counts and cost.

## Agent definitions

- `Jidoka.Agents` owns preview, validation, capability discovery, and the
  definition lifecycle. `Jidoka.Agents.Store` owns the Ash resource and maps
  database results to public revision values.
- Jido validates portable definitions through its public APIs. The application
  starts no Agent pool for definition authoring.
- The catalog lists trusted package references. External input selects an
  exact reference with a string ID and integer version.
- Release audit reads definition summaries through the context boundary.
- Settings accepts a stable user ID.

## Add a boundary

1. Put the public API in the namespace root.
2. Add `use Boundary` to the root with the smallest direct `deps` list.
3. Add only required explicit exports.
4. If a framework needs a concrete module, add a short comment at that export
   or at the call site.
5. Add the new root and required public values to the `Jidoka` surface exports
   only when Web or another top-level surface needs them.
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

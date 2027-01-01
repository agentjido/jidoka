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
- `Realm` depends on `Repo` and `Storage`. It owns Realm definitions and
  host-side access to durable Realm files. Realm bindings use stored IDs
  and host-selected storage. Agent Runtime owns the Agent lifecycle.

Product contexts have these allowed dependencies:

- `Accounts` -> `Authentication`, `Repo`, `Storage`
- `Agents` -> `Chat`, `Realm`, `Repo`, `Storage`. The Chat history Action calls
  the public Chat query at execution time. The Operator workspace Plugin
  uses the public Realm API to bind the default workspace.
- `Chat` -> `Jido`, `Repo`, `Storage`. Chat owns room settings, membership,
  committed history, and reply work. It projects these records into Jido Chat
  Room Runtime values.
- `Inference` -> `Repo`, `Settings`, `Storage`, `Vault`
- `Runtime` -> `Accounts`, `Agents`, `Chat`, `Inference`, `Jido`, `Repo`, `Settings`, `Storage`.
  The Chat reply worker
  claims durable work through Chat and keeps Session and Turn handling in Runtime.
- `Settings` -> `Repo`, `Storage`

Workflow boundaries can compose public context APIs:

- `Onboarding` uses the public Accounts, Authentication, and Inference APIs
  to check the owner and model. It saves the initial Operator revision through
  Agents and the completion flag through Settings in one transaction on the
  repository selected by Storage.
- `Release`, `Startup`, and `System` can coordinate lower boundaries through
  narrow public operations. They must not call another context's `Store`,
  `Domain`, adapter, client implementation, or codec.
- `Jidoka.Supervisor` starts the runtime and its exported OTP children. The
  standalone application starts this supervisor and `JidokaWeb.Endpoint`.
  A host application adds the supervisor to its own tree and mounts
  `JidokaWeb.Routes` in its router.
- `System` owns upgrade checks and stores the automatic-check preference
  through `Settings`. The Web UI reads and controls checks through local
  `System` operations in JidokaLink.
- `JidokaLink` is a top-level client boundary. The contract suite in
  `test/jidoka_link` acts as a client of `JidokaLink`.
  Register each feature explicitly in the Link catalog. Keep its operation
  declarations, Joi schemas, handlers, and response maps in the feature
  module under `lib/jidoka_link/operations`. A published declaration fixes
  the operation ID, Signal version, target field, and optional Elixir
  selector and argument fields. The declaration creates the Jido Signal
  definition used to validate requests and describe the operation in search.
- Run Signal integration scenarios with
  `MIX_TEST_PARTITION=_signal_integration mix test test/integration`.
  This uses a separate test database. If startup reports `reset_required`,
  use a new partition name to create a database with the current schema.
  Use `JidokaTest.Integration.LinkClient.signal/3` to build version 1 Signals
  and `LinkClient.batch/2` to send the list. The client supports in-process
  calls to the public Link JSON API and authenticated WebSocket connections
  to `/link/websocket`. Both modes return decoded replies in request order.
  Use test helpers to prepare fixtures and start the required processes.
  Assert client-visible behavior through Link replies and events. Use context
  tests to verify internal storage and runtime invariants.
  Model scenarios use `setup {Inference, :setup}` to select the model. Give
  each scenario a `model_replies` tag with its prompt and reply pairs for
  offline runs. Set `JIDOKA_INTEGRATION_MODEL` to a `provider:model-id` to run
  the same scenarios with a live model through Jidoka Inference.
  For LM Studio, use a model ID from its `/v1/models` endpoint.

  ```sh
  MIX_TEST_PARTITION=_signal_integration \
    JIDOKA_INTEGRATION_MODEL='lmstudio:MODEL_ID' mix test test/integration
  ```

  LM Studio uses `http://127.0.0.1:1234/v1` by default. Set
  `JIDOKA_INTEGRATION_LMSTUDIO_URL` to use a different base URL. Set
  `LMSTUDIO_API_KEY` if the local API requires a key. Load the model before
  the run so each reply fits within the runtime's 30-second turn wait.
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
  each outbound reply or event. Use an empty list to disable middleware.
  The default middleware logs only operation IDs, Signal IDs, outgoing types,
  and reply correlation at debug level.

`JidokaWeb` is a top-level boundary. It calls the product backend through
`JidokaLink` and mounts the public route entry points of `JidokaAdmin`.
Link calls the public `Jidoka` backend API. Boundary checks Web calls and
aliases during compilation.
`mix precommit` treats Boundary violations as compilation errors.
`JidokaAdmin` calls the backend directly. Its access inspector calls the
public Link grant evaluator without dispatching an operation. The standalone router mounts `/admin`
and `/admin/studio` on the same listener when `dev_routes` is enabled. These
development routes use the browser pipeline and are open without a session.
Agent Turn traces combine saved Chat and Session records with durable Turn
events. In development, the local Turn timeline can load saved message and
model request payloads on demand. The diagnostic export uses a fixed set of
metadata fields for sharing.
`JidokaLink.BrowserAuth` provides the Phoenix authentication hooks and keeps
the account resource inside the Link boundary. Browser password forms send
their submissions to this adapter. Link calls the public backend APIs.
Definition modules and storage stay in the `Agents` context.
`Jidoka.Supervisor` supervises the single `Jidoka.Jido` instance.
Chat runs Room Agents in its `chat` partition. Each Room activation loads
membership and recent history from Ash with Jido checkpoints disabled.
`Jidoka.Runtime` activates saved Agent revisions and runs Session Turns.
It tracks enabled Agent schedules in owner Settings and sends each due prompt
to Chat. Chat saves the prompt and queues the reply in one transaction.
Runtime saves Sessions under a separate key prefix in the Jido persistence
store. One transaction advances the Session head and inserts an immutable
block of Thread entries for the Turn.

Runtime owns the private `Work` resource and the `jidoka_runtime_work` index.
An instance binds one Address to one exact revision from `Agents`. The
checkpoint owns its state. The Session owns request identity and the final
reply. Runtime updates the index in the transactions that mark dispatch and
save the Session. It releases the transaction before calling Jido.
Only Jido can resume a wait, acknowledge a retained result, or passivate
a worker. Admin reads safe projections through Runtime. The public Jidoka
fleet API checks the owner, and the host implements
`Jidoka.Runtime.DecisionPolicy` for human decisions. Without one, nobody
can list or answer a decision. Set `:jidoka, :decision_policy` to
`Jidoka.Runtime.ReviewPolicy` to let the owner approve or deny each tool
call that an Agent submits for review. Runtime keeps the open review
of each Agent in memory so that the policy can describe it. A review that
is open when Jidoka stops cannot be answered after the restart.

Link publishes this work for any Agent or Agent instance: `work.submit`,
`work.get`, `work.cancel` and `work.events` take a grant on the Agent, and
`decisions.list`, `decisions.get` and `decisions.answer` take a grant on the
caller. None of them is specific to one Agent. `work.submit` and
`decisions.answer` reply within a few seconds with the current state while
the work continues. Follow the work with `work.get` or a `work.changed`
subscription.

## External Link clients

Set `JIDOKA_LINK_CLIENTS` to a JSON array of Agent credentials. Each credential
has an `id`, a secret `token` of 32 to 512 bytes, and a `grants` object. Each
key in `grants` is a Link operation ID. Each value lists the exact target IDs
that the Agent can use with that operation.

```json
[
  {
    "id": "automation-agent",
    "token": "<generated-secret>",
    "grants": {
      "agents.get": ["research"],
      "agents.create": ["research"],
      "agents.revise": ["research"],
      "chat.start": ["research"],
      "chat.prompt": ["research"],
      "chat.turn": ["research"],
      "chat.cancel": ["research"],
      "chat.rooms.list": ["automation-agent"],
      "chat.rooms.get": ["room-id"],
      "chat.history": ["room-id"],
      "chat.post": ["room-id"],
      "subscriptions.subscribe": ["room-id"]
    }
  }
]
```

- Connect to `/link/websocket` and offer the `phoenix` subprotocol and
  `base64url.bearer.phx.<token>`. Encode the token as unpadded Base64URL for this
  header. Send one structured-mode Jido Signal JSON object or a JSON array of
  1 to 100 Signals per text frame. The WebSocket frame limit is 1 MiB.
  Link owns JSON encoding and decoding. JidokaWeb owns the connection and moves
  frames between the client and Link.
- Link runs a batch in input order and returns one JSON array with one result
  per item. Each valid Signal uses the connection's grants and the Link
  middleware. Match Signal replies to requests with `linkreplyto`. A malformed
  item gets `{"status":"error","error":{"code":"invalid_signal"}}` at its
  position. If Link cannot encode a reply, it returns a `reply_encoding_failed`
  error object with `linkreplyto`. Link continues after an item failure and
  keeps the effects of earlier items. The WebSocket closes on an empty,
  oversized, or invalid JSON batch before Link runs any items. Subscription
  events use separate frames. Elixir test harnesses can read the item limit
  with `JidokaLink.max_batch_size/0` and decode batch replies with `JSON.decode/1`.
- Send `chat.start` with `agent_id` to open the direct message with that Agent.
  A caller and an Agent share one direct message.
  Send `chat.prompt` with `agent_id`, `room_id`, `text`, and `retry_key`.
  Reuse the same key and text to get the same `turn_id`. Send `chat.turn`
  with `agent_id`, `room_id`, and `turn_id` to read the saved outcome. It
  reports `pending`, `completed` with a reply, `failed` with an error, or
  `cancelled`. Send `chat.cancel` with the same three IDs to cancel a queued
  or active turn. `chat.turn` returns the saved outcome after reconnect.
  Supply an optional `retry_key` in `chat.start` to reuse the same room for
  the same caller and target Agent.
  Use the Link catalog for the versioned Signal types and schemas. Link
  checks the Agent grant for each request. Chat checks room ownership
  and the room's target Agent. A turn read also checks its room and Agent.
- Send `chat.rooms.list` to list rooms where the caller is an active member.
  Grant this query against the caller's own Agent ID. Pass `next` as `after`
  to get the next page. Send `chat.rooms.get` with `room_id` for the room
  details and its active participants. Room reads and posts need a grant
  for the room and active membership.
- Send `chat.history` with `room_id` to read saved messages and thread
  replies. The first page contains the latest messages. Pass `next` as
  `before` for older pages. Each page is in message order. Save `resume`
  from the latest page or a forward page. Pass it as `after` to read new
  messages after `chat.changed` or after reconnect. An empty room also
  returns `resume`. `next` continues in the direction of the current read.
  Set `limit` to 1 through 50. A message has `truncated: true` when its text
  exceeds 16,000 bytes.
- Send `chat.post` with `room_id`, `text`, and `retry_key`. Reuse the same
  key and content to get the saved `message_id`. Supply `reply_to_id` to
  reply to a message or `mention_agent_ids` to mention Agents. The post
  uses the authenticated caller as the author.
- Send `jidoka.link.command.subscriptions.subscribe` with schema
  `urn:jidoka:link:subscriptions.subscribe:1` and data
  `{"event":"chat.changed","target":"room-id"}`. Link checks the grant and
  Chat membership. The reply contains a `subscription_id`.
  Link sends `jidoka.link.event.chat.changed` with that ID and the room ID.
- To watch a turn, use the same subscribe command with
  `{"event":"chat.turn.changed","target":"agent-id","room_id":"room-id","turn_id":"turn-id"}`.
  Link checks the `chat.turn` grant for the target Agent and access to that
  turn. When the turn completes, fails, or is cancelled, Link sends
  `jidoka.link.event.chat.turn.changed` with schema
  `urn:jidoka:link:chat.turn.changed:1` and the subscription, room, Agent,
  and turn IDs. Subscribe before the first `chat.turn` read so a change
  during that read can wake the client. Read `chat.turn` again after the
  event or after reconnect. The event carries IDs and is not replayed.
- To watch an Agent's submitted work, use the same subscribe command with
  `{"event":"work.changed","target":"agent-id"}`. Link checks the `work.get`
  grant for that Agent or Agent instance. Link sends
  `jidoka.link.event.work.changed` with the subscription, the Agent ID and
  the work `id` when the work starts to wait for a decision and when its
  outcome is saved. Read `work.get` after the event.
- Send `jidoka.link.command.subscriptions.unsubscribe` with schema
  `urn:jidoka:link:subscriptions.unsubscribe:1` and data containing
  `subscription_id`. Each connection supports up to 64 subscriptions. They
  end when the connection closes. Subscribe again after reconnecting.
- Connect an MCP client to `/api/mcp` over Streamable HTTP. Supply the token
  in the `Authorization: Bearer` header. Link lists the Agent operations
  on the MCP adapter's allowlist that the configured Agent has grants to use.
  Each tool call uses the Link Signal catalog and middleware.
- Launch an ACP v1 stdio bridge with `JIDOKA_LINK_URL` set to the native Link
  WebSocket URL, `JIDOKA_LINK_TOKEN` set to the client token, and
  `JIDOKA_ACP_AGENT_ID` set to a granted target Agent. From a compiled checkout,
  configure the ACP client to launch this command:

  ```sh
  mix run --no-start --no-compile -e 'case JidokaLink.ACP.run() do :ok -> :ok; {:error, reason} -> IO.inspect(:stderr, reason, []); System.halt(1) end'
  ```

  The bridge supports new sessions, text prompts, and cancellation. Session
  IDs are private Chat rooms. A new bridge process starts with new ACP
  sessions. ACP session reload and history replay are outside this adapter's
  current scope. [ACP v1](https://agentclientprotocol.com/protocol/v1/session-setup)

  Set `JIDOKA_ACP_MODE=work` to run each prompt as tracked work of the Agent
  or Agent instance in `JIDOKA_ACP_AGENT_ID`. The credential needs
  `work.submit`, `work.get` and `work.cancel` on that Agent, and
  `decisions.list`, `decisions.get` and `decisions.answer` on its owner.
  When the work waits for a review, the bridge sends the ACP client a
  `session/request_permission` request with the tool call, and the client's
  choice answers the decision. A dismissed request cancels the work.
- For A2A v1 JSON-RPC, use `/api/a2a/<agent-id>` and send the same bearer
  token in the `Authorization` header. Get the Agent Card from
  `/api/a2a/<agent-id>/.well-known/agent-card.json`. The adapter supports
  text `SendMessage`, `GetTask`, and `CancelTask`. Set `returnImmediately`
  to `true` to get a task ID without waiting for a reply. Retrying an initial
  message with the same `messageId` and text reuses its room and task. Use
  the returned `contextId` for the next message. The adapter returns one
  task per turn. Task listing, streaming, and push updates are outside the
  current scope. [A2A v1](https://a2a-protocol.org/latest/specification/)

## Export rules

A boundary always exports its root. Add another export only for one of these
reasons:

- It is a public value type.
- Capability metadata leaves `Agents` as JSON values. Executable targets stay
  inside the trusted catalog.
- A framework requires the concrete resource module. Current examples are the
  account resources.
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
- Agents owns the built-in Operator definition and reserves the `operator`
  ID for onboarding. [Onboarding](onboarding.md)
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

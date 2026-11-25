# Onboarding architecture

First run opens the mount root. This is `/` in standalone Jidoka and
`/jidoka` in the Pickle example. The owner can change the display name of the built-in
Operator and select a model. The form starts with `Jido` as the display name.
`operator` is the fixed Agent ID. Setup opens the Operator's private Chat at
`/agents/operator` after it saves the Agent. The owner can send a message
from that screen.

## Ownership

| Fact | Owner |
| --- | --- |
| Draft name, chosen model, and progress | `JidokaWeb.OnboardingLive` |
| Owner identity | Accounts |
| Encrypted provider keys and model aliases | Inference |
| Operator code definition and saved revision | Agents |
| Completion rules | Onboarding |
| Durable completion | The `onboarding.completed` setting |

The browser uses the local `JidokaLink.onboarding/1` and Chat operations, and
the Link browser authentication adapter. Link calls the public `Jidoka` API. Desktop
shows the local owner claim and can discover models before sign-in. Hosted
requires the owner to sign in before discovery. A Phoenix host can supply
the verified owner through its own session and a Jidoka identity binding.
An owner session is required
to see provider status, save a key, or finish setup.

## Verification and recovery

Inference finds available models and can recommend one from the existing
model aliases. Setup filters the model list for text support. Onboarding
verifies the selected provider-qualified model with a short text request.
The owner can retry or select a different model when the request fails.

Onboarding serializes finish requests. It writes the initial Operator
revision and completion flag in one transaction through the selected
repository. The revision stores the name and model. The Inference vault
stores the keys. A retry after completion returns the same ID. An existing
different definition at `operator` causes a conflict and keeps setup open.
Agents reserves the ID and the code definition for setup. Chat uses the
saved revision when the Operator receives a Turn.

An existing installation with a completion flag and no saved Operator
still opens `/agents`. A factory reset still uses the existing fresh database
procedure. [Storage operations](../operations/storage.md)

The Operator DSL is in `lib/jidoka/agents/operator/agent.ex`. On the next new
Turn, Agents saves a revision if the code definition changed. It keeps the name
and model from setup. Runtime applies the revision at the same Agent Address
when the Agent is idle.

The Operator runs its own ReAct Flow in `reasoning.ex` in the same folder.
Its `run_lua` tool is defined in `run_lua.ex`. It calls published JidokaLink
operations under the `operator` Agent identity. The system prompt lists the
inventory and Chat queries. Lua uses `catalog.search` to find operations and
their input schemas. Link checks each request against the operation schema
and the grant for its target. The Operator can list the system inventory
and its rooms, read rooms that it belongs to, and post to the current room.
To grant more published operations, configure exact operation and target
pairs for the `operator` ID in `JIDOKA_LINK_CLIENTS`.

In a private human-to-Operator chat, Lua also provides `remember_note` and
`recall_note`. These functions use a bounded collection in the Operator's
durable Agent state. Each conversation has its own notes. The `realms` block
declares the `default` Realm. The workspace Plugin binds it on a private Chat
Turn and creates it with the `local-files` profile if necessary. The files are
in `realms/default` under the Jidoka data directory. Trusted Actions can use
`Workspace.file/4` to work with that binding.

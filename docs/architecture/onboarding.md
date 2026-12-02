# Onboarding architecture

First run opens the mount root. This is `/` in standalone Jidoka and
`/jidoka` in the Pickle example. Setup has three steps on that address.

| Step | Address | Result |
| --- | --- | --- |
| Owner | `/` without an owner session | The owner signs in |
| Operator | `/` or `/?step=operator` | The owner names the built-in Operator |
| Inference | `/?step=inference` | The owner selects a source and a model |

The Owner step shows one sign-in method. Desktop claims or continues as the
local owner. A hosted Jidoka with mail delivery and an owner email sends a
sign-in link. Other hosted installations use the password form, and the first
account becomes the owner. The sign-in page at `/sign-in` keeps the other
methods. A provider account can sign in only after the owner links it in
Settings.

When the mailer keeps mail in local memory, Jidoka can show the sign-in
link on the page. The sign-in origin, enabled listeners, request host,
and client address must all be on loopback. This is the default in
development, so setup does not need SMTP.

The Operator step starts with `Jido` as the display name and saves the chosen
name in the `onboarding.operator_name` setting, so a reload keeps it.
`operator` is the fixed Agent ID. The Inference step groups the models by
source: a local model server, an Agent CLI, a provider key from the
environment, or a saved provider key. Setup opens the Operator's direct message at
`/chat/dm/operator` after it saves the Agent. That address moves to the
room address, `/chat/:room`. The owner can send a message
from that screen. Setup does not connect external services.

## Ownership

| Fact | Owner |
| --- | --- |
| Chosen model and progress | `JidokaWeb.OnboardingLive` |
| Draft Operator name | The `onboarding.operator_name` setting |
| Owner identity | Accounts |
| Encrypted provider keys and model aliases | Inference |
| Operator code definition and saved revision | Agents |
| Completion rules | Onboarding |
| Durable completion | The `onboarding.completed` setting |

The browser uses the local `JidokaLink.onboarding/1` and Chat operations, and
the Link browser authentication adapter. Link calls the public `Jidoka` API. Desktop
shows the local owner claim. Model discovery starts on the Inference step,
after the owner signs in. A Phoenix host can supply
the verified owner through its own session and a Jidoka identity binding.
An owner session is required
to see provider status, save a key, or finish setup.

## Sources and the default model

Claude Code and Codex are Agent CLI sources when Jido Harness reports the
CLI as ready. Their model references are `claude_code:default` and
`codex:default`. Each uses the model that the CLI is configured to use.
`Jidoka.Inference.Harness` sends each model request as one Harness run in an
empty directory. It describes the request's tools in the prompt and reads a
JSON reply as tool calls, so Jidoka runs the tools under its own limits and
grants. A run does not report token usage. A provider error that the CLI
prints as its reply fails the request.

Setup selects a default from the first group that has a model:

1. A model alias in Settings.
2. A provider key that the owner saved.
3. Anthropic, OpenAI, or Google with a key from the environment, in that order.
4. A local model server.
5. An Agent CLI.
6. Any other provider, in catalog order.

A group gives its newest model that can call tools.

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

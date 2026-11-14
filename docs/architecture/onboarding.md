# Onboarding architecture

Onboarding is one global workflow for a Jidoka installation. It creates the
single owner, selects the concrete model for the `fast` role, provisions the
first Agent, and hands the durable onboarding room to that Agent.

## Ownership map

| Concern | Owner | Rule |
| --- | --- | --- |
| Route classification | `JidokaWeb.Router` | A router scope selects the onboarding or protected pipeline. |
| Browser access decision | `JidokaWeb.Plugs.OnboardingGate` | The gate accepts a semantic surface. It does not inspect product paths. |
| Registration routes | `JidokaWeb.Plugs.RegistrationGate` | This authentication adapter limits the AshAuthentication registration endpoints. |
| Active workflow and conversation state | `Jidoka.Onboarding.GuideAgent` | The Guide Agent owns the FSM and all transient setup state. |
| Side-effect coordination | `Jidoka.Onboarding` | The coordinator scans, verifies, provisions, and delegates transitions to the Guide Agent. |
| Durable completion | `Jidoka.Settings` | The system setting `onboarding.completed` is the only durable onboarding value. |
| Model detection and recommendation | `Jidoka.Inference` | The scan recommends the configured `fast` model when it is usable. |
| Model-role persistence | `Jidoka.Inference` settings | A successful probe aligns `fast` with the selected concrete model. |
| Default Agent definition | `Jidoka.Onboarding.AgentProvisioner` | Code defines the stable Agent identity, template, and model role. |
| Scripted room turns | `Jidoka.Onboarding.ConversationScript` | Stable message IDs make deterministic turns safe to apply more than once. |
| Room and Agent messages | `Jidoka.Chat` | The onboarding room is permanent chat history. |
| Desktop factory reset | Desktop host or launcher | The host stops all services and removes the complete local data set. |

## State ownership

Onboarding has no resource, table, or database domain. The supervised
`GuideSession` holds one `GuideAgent` process state. The Agent owns the current
FSM scene, the selected name and model, owner facts, retry errors, and the
transient guide conversation.

A browser reconnect reads the same Guide Agent while the application is
running. If the application stops before completion, the transient setup flow
starts again. Durable facts remain with their normal owners: Accounts owns the
owner, Inference settings own the selected `fast` model, Agents owns the
permanent Agent, and Chat owns the permanent room.

After a successful handoff, `Jidoka.Onboarding` writes the system setting
`onboarding.completed` as `true`. Route and API gates use this boolean. They do
not infer completion from a user field, Agent row, chat row, or transient Guide
Agent scene.

## Route gate

The router knows which product routes need a completed setup. It applies one
of these pipelines:

- `:setup_incomplete` allows the onboarding surface only while setup is not
  complete.
- `:setup_complete` allows protected product surfaces only after setup is
  complete.

`OnboardingGate` receives `surface: :onboarding` or `surface: :protected`.
It must not contain route prefixes. A new protected scope is safe when it uses
the protected pipeline. This makes route coverage visible in the router.

The registration gate is separate because it adapts authentication routes. A
Desktop installation creates its owner inside onboarding. A hosted
installation uses the normal registration rule from `Jidoka.Onboarding`.

## First Agent and model

Database migrations define storage. They must not create the first Agent or
contain its product definition. A migration cannot safely use current product
code, model settings, credentials, or runtime checks.

The provisioner owns one stable Agent ID, `jido`. The name chosen during
onboarding changes the display name of this first Agent. It does not create a
new Agent type or a new global identity.

The model flow is:

1. The scan checks compatible concrete models.
2. The assessor prefers the current `fast` mapping when that model is usable.
3. The owner confirms a concrete model.
4. Jidoka probes that model.
5. A successful probe saves that concrete model as the `fast` mapping.
6. The provisioner reads `fast` and stores the resolved concrete model in the
   Agent document.

The role is the product default. The concrete model in the Agent document is
the durable execution definition. A later settings change does not silently
rewrite an existing Agent definition.

Installed Ollama tags can be absent from LLMDB. Inference checks Ollama's
`/api/show` capability list for completion and tools, then creates an inline
ReqLLM model for its `/v1` endpoint. The saved role and Agent definition keep
the concrete string tag. Runtime request translation stays at the Inference
transport edge. A tag name alone does not prove tool support. Other local
providers still need compatible catalog metadata.

An owner can scan local models again from provider setup. This uses the
existing Guide Agent scan transition and preserves the owner.

## Onboarding room

The room ID is `room_onboarding`. It is not a temporary tutorial view. The
handoff appends deterministic script messages, attaches the first Agent, and
asks that Agent for its first real response. Later owner messages and Agent
responses use the same room. The workbench can show the complete history.

The Jidoka room row, bindings, Sessions, and Messages are durable authority.
The local Jido room Agent is transient working state. It must not create a
second checkpoint for room membership or chat history.

Add or change deterministic copy in `ConversationScript`. Each scripted turn
must have a stable message ID and step name. Do not put passwords, provider
keys, raw scan output, or raw session identifiers in the script.

`Jidoka.Onboarding.GuideAgent` remains the workflow authority. The script
presents facts from a completed transition. It does not decide a transition or
change state.

## Clean reset

For development, run this command from the Jidoka repository:

```sh
mix ecto.reset
```

This resets the selected development database. It is the quick way to test a
fresh onboarding flow.

A packaged Desktop factory reset is larger than account deletion. Desktop data
can include the SQL database, object data, model cache, backups, and Keychain
secrets. Deleting only `~/.jido` can leave credentials in Keychain. It can also
target the wrong directory when `JIDO_HOME` has a custom value.

The running web application must not delete its own database. A future
**Factory reset this device** action belongs to the Desktop host. The host must:

1. Show the exact data root and require explicit confirmation.
2. Stop Jidoka and SeaweedFS.
3. Hold the data-root lock.
4. Move the data root to a dated recovery location, or remove it when the user
   explicitly requests permanent deletion.
5. Remove Jidoka-owned Keychain entries.
6. Create a new data root and restart the application.

A hosted **Delete my account** feature is a separate product and retention
workflow. It must not use the Desktop factory-reset operation.

Session messages retain their structured inference payload. The public
`Jidoka.Sessions.visible_text/1` projection selects only text parts for Chat
and the workbench. Thinking parts are not included in visible replies.

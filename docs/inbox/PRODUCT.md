# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users

Jidoka is for one owner who develops and operates Jido Agents. The owner can
use it in the packaged desktop application or through the hosted server.

## Product Purpose

Jidoka is an Agent server and control plane built on Jido. It lets the owner
create, operate, inspect, and converse with Agents.

The first-run experience must help the owner configure an LLM, enter one
working example Agent, and start a useful conversation with that Agent.

## Positioning

Jidoka combines durable, data-defined Agent records with the Jido Agent
runtime. The interface must make stored configuration, runtime state, and
conversation activity understandable without exposing internal complexity by
default.

## Operating Context

The owner can connect a local model server or save credentials for a remote
provider. After setup, the owner works with Agents, conversations, trusted
Actions, system health, and model settings.

The primary first-run path is:

1. Choose or configure an LLM.
2. Confirm that the model connection works.
3. Open a prepared example Agent.
4. Send the first message.
5. See a clear response and understand that the Agent is ready.

## Capabilities and Constraints

- The application uses Phoenix LiveView and also runs inside a Tauri desktop
  shell.
- Jidoka is single-user.
- Local and remote model providers are supported.
- Saved provider keys stay encrypted and are not returned to the browser.
- The current Agent, Action, System, Settings, authentication, and onboarding
  functions must remain available.
- The first mockup focuses on onboarding through the first Agent conversation.

## Brand Commitments

- Preserve the Jidoka name.
- Use the Tauri application icon as the only visual reference for the new
  direction.
- Keep the interface simple.
- Do not inherit the current DaisyUI appearance as visual authority.

The icon is at `rel/app/src-tauri/icons/icon-1024.png`.

## Evidence on Hand

- Product behavior and operating rules are documented in `README.md`.
- Application routes are defined in `lib/jidoka_web/router.ex`.
- The current onboarding surface is in
  `lib/jidoka_web/live/onboarding_live.html.heex`.
- The main Agent and conversation surface is in
  `lib/jidoka_web/live/agent_workbench_live.html.heex`.
- The Tauri application icon is the approved visual reference.
- No customer claims, benchmarks, testimonials, or commercial proof are
  available. Future design work must not invent them.

## Product Principles

- Reach the first useful Agent conversation with few decisions.
- Show only the information needed for the current task.
- Keep advanced runtime and system controls available but secondary.
- Make connection, storage, and Agent status clear and trustworthy.
- Preserve user data and state when the interface changes.

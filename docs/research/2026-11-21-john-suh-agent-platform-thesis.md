---
title: John Suh’s 2027 agent platform thesis
status: reviewed
last-reviewed: 2026-11-22
---

# John Suh’s 2027 agent platform thesis

John Suh published this proposal on X. The post showed November 21, 2026,
in Brave. The capture below comes from the post and its four attached images,
read directly on November 22. The proposal is external source material for
Jidoka product and architecture discussions. The comparison records the
local checkout and plan as reviewed on November 22, 2026. The research
questions are open. [Original post](https://x.com/john_ssuh/status/2124336124172935336)

## Original attachments

The files below are copies of the four images from Suh’s post, in post order.

| Local copy | Original |
| --- | --- |
| [1. Agents, computers, and filesystem](assets/john-suh-agent-platform/01-runtime-and-files.jpg) | [X attachment 1](https://x.com/john_ssuh/status/2124336124172935336/photo/1) |
| [2. Conversations, inbox, and events](assets/john-suh-agent-platform/02-conversations-and-events.jpg) | [X attachment 2](https://x.com/john_ssuh/status/2124336124172935336/photo/2) |
| [3. Workflows and apps](assets/john-suh-agent-platform/03-workflows-and-apps.jpg) | [X attachment 3](https://x.com/john_ssuh/status/2124336124172935336/photo/3) |
| [4. App customization and layouts](assets/john-suh-agent-platform/04-custom-apps.png) | [X attachment 4](https://x.com/john_ssuh/status/2124336124172935336/photo/4) |

## Product thesis

Suh predicts that one general-purpose agent platform will become the main
application layer. Existing software would primarily supply data to that
layer. He sees this as a direction for ChatGPT and Claude and expects an
independent company to own it. A million-agent swarm describes the scale
he imagines.

He compares the platform to a garden. Each customer supplies its own
starting material. People, agents, and signals from the business guide how
the applications and workflows change over time.

## Technical proposal

- **Agent runtime.** Run each agent harness as an isolated actor. Keep agent
  definitions, instances, and sessions separate. Isolation lets agents add
  their own extensions and hooks while different agent loops share one
  backend. [Attachment 1](https://x.com/john_ssuh/status/2124336124172935336/photo/1)
- **Execution environments.** Use local computers and cloud sandboxes cloned
  from checkpoints. One agent can use several computers, and several agents
  can share a computer. Agents can configure these environments.
  [Attachment 1](https://x.com/john_ssuh/status/2124336124172935336/photo/1)
- **Shared filesystem.** Store definitions, code, apps, and files in a shared
  POSIX filesystem. Apply access controls independently of the machine.
  Permissions can depend on the agent, the person who started the turn,
  or both. [Attachment 1](https://x.com/john_ssuh/status/2124336124172935336/photo/1)
- **Conversations and inbox.** Agents use a tool to post messages to shared
  conversations. People use an inbox for approvals, questions, and review
  of intermediate work. Raw agent sessions remain available for inspection
  and debugging. [Attachment 2](https://x.com/john_ssuh/status/2124336124172935336/photo/2)
- **Business signals.** Each customer can define listeners for email, Kafka,
  WebSockets, database changes, and other events. Agents can build listeners
  as needed. Code or an agent can convert events into signals that start work.
  [Attachment 2](https://x.com/john_ssuh/status/2124336124172935336/photo/2)
- **Durable workflows.** Define long-running workflows in code for each
  customer. A workflow can combine deterministic steps with agent steps.
  [Attachment 3](https://x.com/john_ssuh/status/2124336124172935336/photo/3)
- **Customizable apps.** Store interfaces as apps in the filesystem, including
  the platform’s own conversation page. Users can copy the source and ask
  agents to change it. The platform can host apps inside messages, beside
  chat, or in windows, panels, and canvases.
  [Attachment 3](https://x.com/john_ssuh/status/2124336124172935336/photo/3) ·
  [Attachment 4](https://x.com/john_ssuh/status/2124336124172935336/photo/4)

## Business argument

Suh uses tax review as an example. Accounting firms can review the same
forms and still use different procedures. Vendors often rely on
implementation teams to configure the software for each firm. Suh expects
people to ask agents to make those changes directly, down to individual
screens. This is his case for a general platform over industry-specific
SaaS. [Attachment 4](https://x.com/john_ssuh/status/2124336124172935336/photo/4)


## Comparison with Jidoka

The strongest match is the use of durable Agent identities, with Chat as
the human surface and execution details available for inspection. Jidoka's
organization plan also defines who can delegate work, what a worker can
access, and who accepts its result. Suh's proposal gives more scope to
customer-defined event sources and interfaces.

| Area | Current architecture | Planned work or gap |
| --- | --- | --- |
| Agents | One Jido instance owns the Agent pool. Runtime derives trusted Agents from stored definitions and controls their lifecycle. Sessions are durable records separate from Agent state. | The organization plan adds a permanent main Agent, parent-child grants, and hidden Workers. Jido Agent process isolation provides a starting point. Each harness executing its own generated extensions would need a separate execution and authority policy. [Runtime](../../lib/jidoka/runtime.ex) · [Sessions](../../lib/jidoka/sessions.ex) · [Organization plan, R2–R4 and R10](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md#requirements) |
| Workspaces and execution | Jidoka opens Jido Workspace handles with a policy and a configured storage adapter. The integration includes file operations, capture, and command execution through Jido Workspace. | The plan gives Workspace owners durable files and grants Workers scoped access. Cross-Workspace work uses contracts and artifact references. Suh's shared POSIX filesystem, per-file permission model, and scheduling across local machines and checkpointed sandboxes remain outside the evidenced product contract. [Workspaces](../../lib/jidoka/workspaces.ex) · [Storage configuration](../../lib/jidoka/storage/filesystems.ex) · [Organization plan, R5–R6 and R19](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md#requirements) |
| Chat and human review | Chat owns durable room messages. Sessions and background runs have separate records. The Runs API supports a durable human approval flow. The Agent Inbox buffers incoming Signals for an Agent. | The plan makes Chat primary, adds Work and Debug views, and calls for an owner Andon board for stops and Work waiting for review. A common inbox for questions, approvals, and artifact review is an open product question. [Chat](../../lib/jidoka/chat.ex) · [Approval flow](../../lib/jidoka/runs/agent_approval_flow.ex) · [Ingress](../../lib/jidoka/ingress.ex) · [Organization plan, R13 and R24](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md#requirements) |
| Events and workflows | Ingress accepts Signals through an HTTP endpoint and buffers them durably. Schedules can start Timer delivery runs. Background runs use Jido Durable for specific workflows, including approval, readiness, and Timer delivery. | The planned Signal Bus routes coordination notices and Work Contract references. Durable Work Contracts hold the work and authority across restarts. Customer-authored listeners and a way to install customer-defined durable workflows are open questions. [Router](../../lib/jidoka_web/router.ex) · [Runs](../../lib/jidoka/runs.ex) · [Organization plan, R7–R9](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md#requirements) |
| Custom applications | Phoenix LiveView supplies the product interface. Jido Workspace supplies a place for files and artifacts. | The Chat plan includes artifacts and a Work details panel. It contains no contract for installing or copying the product UI as a Workspace app. Suh's claim that agent customization could displace industry-specific SaaS is a product hypothesis. [Router](../../lib/jidoka_web/router.ex) · [Organization plan, key flows](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md#key-flows) |

The organization plan is marked planning-blocked. It identifies U1–U6
and U17 as work that can start under separate implementation authority.
Other units depend on package prerequisites or owner decisions about
reset, archive, Chat cardinality, Chat participation, and VSM role identity.
Its scale criterion is a bounded test with at least 100 durable Agents.
Suh's million-agent figure describes his long-term vision. Jidoka currently
has one authenticated owner, and the plan excludes shared tenant
administration. [Organization plan, work graph](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md#work-graph)
· [Jidoka authentication](../jidoka-1.0-preview.md#authentication)

## Research questions in priority order

1. **Can one review view reduce the owner's work?** Use the planned Andon
   board to test one returned artifact and one approval. Show the proposed
   action, evidence, and version under review. If that version changes,
   require a new decision. Measure time from first view to resolution and
   whether the owner can act with the information in the view.
2. **Can one external event start recoverable work?** Try one source with
   a narrow grant and a filter. Once Work Contracts exist, trace the event
   through durable Ingress to one contract and its result. Check duplicate
   delivery, restart during dispatch, and removal of source access before
   considering a general listener system.
3. **Can one Workspace artifact become a reusable review app?** Use one
   workflow, such as reviewing a document against a checklist. Make the
   review interface a copyable artifact. Compare the effort to change it
   against changing a fixed product screen. Check file scope, the app
   version used in the review, and whether the change can be reversed.
4. **Can execution move while file authority stays fixed?** Try the same
   scoped Work Contract in two execution environments. Check that access,
   artifact identity, and recovery stay consistent when one environment
   stops. Use the result to decide if provider support needs more work.

The first two questions use Jidoka's planned work and current Ingress
boundary. The last two test Suh's customization and execution claims on
one bounded case each. The market prediction and large-scale execution
claim remain open.

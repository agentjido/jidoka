# JidokaOps

This document describes the earlier Ops design. See
[External Link clients](module-boundaries.md#external-link-clients) for the
current MCP endpoint and JidokaLink.

`JidokaOps` is the curated operation boundary for Agents and machine clients.
It owns operation discovery, principal and surface policy, and dispatch. It
does not own backend state or business rules.

## Dependency direction

`JidokaOps` depends on the public `Jidoka` surface and its exported context
roots. `Jidoka` does not depend on `JidokaOps`.

An operation handler calls the context that owns the work:

```text
Jido Action --+
              +--> JidokaOps --> Jidoka context
MCP tool -----+
```

MCP remains at `/api/mcp`. Its authentication, Handler, Plug, and Supervisor
are under `JidokaOps.MCP`.

## Catalog rules

Each operation has:

- a stable ID and positive version;
- one handler;
- allowed principal kinds;
- explicit surfaces;
- an effect and risk classification.

Registration and exposure are separate. An operation without an MCP surface
cannot become an MCP tool. An operation without a Jido Action surface cannot
become an Agent tool.

The initial catalog contains the existing read-only Jido Connect catalog MCP
operations and two Agent Signal operations:

- `jidoka/ops/signals/send` puts a Signal in another Agent's durable Inbox;
- `jidoka/ops/signals/claim` claims the next Signal from the current Agent's
  Inbox.

The Signal source and claim Inbox identity come from trusted Agent execution
context. They do not come from model arguments. The target of a send operation
is validated model input.

Jidoka also has an automatic Inbox Delivery Coordinator. It uses Inbox claims
and durable Agent Operations. The manual claim operation remains registered,
but no stored Agent capability selects it. Automatic delivery is the current
product consumption path.

## Current limit

The Signal Actions are registered only in `JidokaOps`. They are not yet
registered in `Jidoka.Capabilities`, so no stored Agent can select them yet.
Add manual settlement operations for complete, defer, and fail before a
profile makes claim available to Agents. Then add a capability-provider
contract that does not reverse the dependency from `JidokaOps` to `Jidoka`.

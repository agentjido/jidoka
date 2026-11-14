---
title: Jido v3 recovery gate
module: Jidoka
tags:
  - recovery
  - jido-v3
  - operations
problem_type: verification
---

# Jido v3 recovery gate

Run the named gate after a Jido or Jidoka durability change:

```sh
mix jido_v3.recovery
```

Run the same gate for the server storage target:

```sh
MIX_TARGET=server mix jido_v3.recovery
```

The gate covers durable Agent identity and lifecycle, exact result handoff,
automatic Inbox delivery, Session and Chat publication recovery, durable runs,
human approval, Timer delivery idempotency, and permanent deletion tombstones.
The Agent creation suite also proves that a missing historical checkpoint is a
visible failure and does not cause silent Agent recreation.

Jido core has the same command. Its gate covers durable activation, retained
turn results, deletion tombstones, and Timer recovery:

```sh
cd ../jido_core/jido
mix jido_v3.recovery
```

The release gate remains stricter than this focused recovery gate. Run
`mix precommit` in Jidoka, and run `mix ci` in Jido core, before delivery.

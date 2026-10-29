# Anonymous product analytics

`Jidoka.Analytics` is the local boundary for product analytics. The first
implementation has no external destination and makes no network request.

## Safety rules

Consent defaults to `:denied`. `Jidoka.Analytics.emit/2` validates an event
before it checks consent. It creates an installation identity and calls a
reporter only when consent is `:granted`.

Each event name has a versioned allowlist of property names and types. The
allowlist has no free-text product fields. It rejects unknown fields and fields
that can contain prompts, responses, API keys, email addresses, Actor
definitions, file paths, or raw errors. A reporter receives only a validated
`Jidoka.Analytics.Event`. Validation errors do not repeat unknown or prohibited
field names or values.

The installation identity is a random UUID. It contains no account or device
data. Desktop builds store it in `analytics/installation_id` below the Jidoka
data root with file mode `0600`. A configured `:installation_identity_path`
can select another trusted path. Jidoka does not create the file when consent
is denied during `emit/2`. An explicit `installation_id/0` call creates it.
Server builds must configure a trusted identity path before they grant consent.

## Reporter boundary

The default `Jidoka.Analytics.Reporters.Telemetry` reporter emits one local
event on `[:jidoka, :analytics, :product_event]`. Its metadata contains only
the event name, schema version, anonymous installation identity, event time,
and validated properties. Existing telemetry metric definitions can count
these events. No telemetry reporter sends them outside the process today.

A future destination must implement `Jidoka.Analytics.Reporter`. It must not
accept an unvalidated map or add protected content. Reporter failures become
the stable `:reporter_failed` result. Raw destination errors do not enter the
public result or diagnostic telemetry.

## Process decision

There is no analytics GenServer in the first implementation. The local
telemetry reporter has no blocking input/output, queue, retry, or batch. A
GenServer would add process state without a current delivery need.

When Jidoka adds a network destination, that reporter can own a supervised
buffer. Add it only when the destination has defined limits for queue size,
batch size, retry delay, event age, shutdown flush, and exporter backpressure.
The public `Jidoka.Analytics` API and event schemas do not need to change for
that addition.

## Current limits

The consent value is application configuration. A product settings flow must
store a durable user choice before external delivery is enabled. Product call
sites can be added after their exact event schema and consent behavior are
approved. The present code supplies the safe boundary, local reporter, stable
identity, and initial schemas only.

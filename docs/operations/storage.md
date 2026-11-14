# Storage operations

Jidoka has two fixed release targets. A running release cannot change its data
store.

| Target | Build input | Repo | Durable database |
| --- | --- | --- | --- |
| Server | `MIX_TARGET=server` | `Jidoka.Repo.Postgres` | PostgreSQL |
| Desktop | `MIX_TARGET=desktop` | `Jidoka.Repo.Sqlite` | `$JIDO_HOME/state/jidoka.sqlite3` |

Both targets use the same object storage contract. Desktop uses the bundled
SeaweedFS S3 service. Server connects to an S3-compatible network service.
SQL stores records, references, ownership, and lifecycle state. S3 stores
immutable bytes. Do not store object bytes in SQL rows.

Permanent Agent deletion uses `jidoka_agent_deletions` as a saved state machine
and final tombstone. Product records remain authoritative until Jido confirms
native durable deletion. A completed tombstone reserves the external Agent ID;
normal Agent creation cannot reuse it.

## Object storage boundary

`Jidoka.Storage.ObjectStore` is the content-addressed byte boundary.
`Jidoka.Storage.S3` provisions and checks the S3 bucket. Jido VFS supplies the
file operations below that boundary. Jido Workspace supplies workspace policy
and lifetime above it.

The application startup order is:

1. Check the SQL schema.
2. Import an S3 bootstrap credential into the encrypted Jidoka vault.
3. Create the configured bucket when it does not exist.
4. Set and verify AES-256 default bucket encryption.
5. Load model credentials and continue normal startup.

The S3 endpoint, bucket, and region are configuration. The access key, secret
access key, and optional session token are credentials. Jidoka stores them in
`jidoka_storage_credentials` through AshCloak. The plain values must not stay
in application configuration or logs.

Use these variables for a Server release or for an external development S3
service:

```text
JIDOKA_S3_ENDPOINT
JIDOKA_S3_BUCKET
JIDOKA_S3_REGION
JIDOKA_S3_ACCESS_KEY_ID
JIDOKA_S3_SECRET_ACCESS_KEY
JIDOKA_S3_SESSION_TOKEN
```

Jidoka imports the credential variables at startup and removes them from its
process environment. A later start can use the encrypted stored credential.
The endpoint, bucket, and region are still required runtime configuration.

On Desktop, Tauri owns the SeaweedFS binary, process, loopback ports, and
Keychain bootstrap secrets. The BEAM does not start or supervise SeaweedFS.
Tauri starts SeaweedFS first, waits for its S3 port, and starts Jidoka. It stops
both processes for Stop, Restart, and Quit. SeaweedFS data stays under:

```text
$JIDO_HOME/stores/seaweedfs
```

The Desktop data-root lifecycle is:

```text
$JIDO_HOME/
  state/jidoka.sqlite3
  stores/seaweedfs/
  cache/lumis/
  backups/
```

Do not remove `stores/seaweedfs` while object references remain in SQL. The
current SQLite backup command does not include SeaweedFS object data. A full
Desktop recovery set must keep the SQL backup, the SeaweedFS data, and the
required Keychain keys together.

Development and test use the Desktop target when `MIX_TARGET` is not set. This
default supports a checkout that can run without PostgreSQL. Set
`MIX_TARGET=server` to use PostgreSQL during local work. Production builds must
set `MIX_TARGET` to `server` or `desktop`.

The build target is fixed in the release. Release commands find the one
packaged release executable. The default Desktop home is `~/.jido`. Agent
definitions and events use Ash. Jido checkpoint bytes use the official AshJido
persistence adapter against the same selected Repo.

The consolidated Jido revision `05723b96c6ead47dec04fe69b1c34ad62f999c54`
uses persistence record format 3 and `jido:agent:v3:` keys. It does not read
format-1 records from the earlier Jidoka lock. The local upgrade does not
convert, remove, or overwrite existing records. Test the upgrade with isolated
data. Do not start this artifact on an existing installation until a supported
upgrade or a separate fresh-data policy is approved.

Explicit Hibernate checks the settled durable snapshot before it stops the
activation. An open review wait cannot pass this public stop path in the
selected core revision. The operation reports failure within its time budget;
it does not cancel the wait or report a successful Hibernate. This is a runtime
limit until core supplies a public wait-passivation contract.

Jido owns checkpoint keys, bytes, formats, revisions, validation, replacement,
and compare-and-swap writes. Jidoka owns Agent documents, Agent events, and the
durable definition workflow status. Jidoka does not decode or change Jido
checkpoint records. A storage operator must not use Agent rows to infer or
replace checkpoint state.

## Schema authority

The current schema is a clean break for an unreleased product. A valid database
has these durable tables:

- `jidoka_agents`
- `jidoka_agent_events`
- `jidoka_agent_operations`
- `jidoka_background_runs`
- `jidoka_run_approvals`
- `jidoka_agent_schedules`
- `jidoka_sessions`
- `jidoka_session_requests`
- `jidoka_messages`
- `jidoka_ingress_inboxes`
- `jidoka_ingress_items`
- `jidoka_ingress_credentials`
- `jidoka_ingress_lifecycle_entries`
- `jido_persistence_records`
- `jidoka_storage_credentials`

The product does not support a prior table layout. Do not start this version
with an old development database. Do not restore a backup that lacks
`stream_version`, `definition_version`, or `definition_status`. Apply all
packaged migrations before startup. Schema checks fail closed when a completed
migration set does not match the current catalog.

The data has three authorities:

- Stored data is the canonical Agent document, stream version, definition
  version, definition status, enabled intent, and activation intent in the
  Agent tables.
- Derived data is the rebuildable public contract, operations, Jido definition,
  and initial runtime state. It has no table.
- Runtime data is the observed Jido Agent pool membership, process state, user
  state, errors, and checkpoints. Jido owns it.
- Agent Operation data stores one idempotent request, its exact Jido Turn ID,
  and the terminal result that Jidoka has accepted.
- Background Run data stores product identity, workflow kind, product state,
  the opaque Jido run ID, and one published product outcome. Jido stores the
  Flow continuation and execution result in `jido_persistence_records`.
- Approval data stores one named human request and one final decision for a
  Background Run. Jidoka saves the decision before it signals the Jido run.
  Jido owns the durable wait checkpoint and resumes the Flow exactly once.
- Session data stores one Agent identity, the Agent stream version at Session
  creation, the owning Agent definition version, the open or closed boundary,
  and ordered Messages.
- Inbox data stores complete Signal envelopes, per-Agent consumption leases,
  hashed ingress credentials, and append-only item lifecycle entries.
- Schedule data stores delayed and recurring occurrence times, generations,
  delivery leases, and acknowledgement results for one Agent. Each accepted
  occurrence also has one `timer_delivery` Background Run, keyed by the Timer
  delivery identity.

## Agent Operation boundary

Jidoka stores an Agent Operation before it submits the Signal. The operation
ID is also the caller-supplied Jido Turn ID. A retry uses the Agent ID and
idempotency key to return the same operation. The same key with different
Signal data fails.

Jido keeps one exact terminal Turn result in its checkpoint record. Jidoka
reads that result without activating a hibernated Agent, copies a portable
result into the Agent Operation row, and then waits for explicit
acknowledgement. A pending result blocks later mutable Turns. Acknowledgement
clears the Jido result first and then marks the Jidoka operation as
acknowledged. Both actions are safe to retry.

Public operation APIs return only process-neutral data. They do not return a
PID or a `Jido.AgentServer.Pending` value.

## Agent Schedule boundary

One schedule row belongs to one stable Agent ID. Jido Timer owns cron
definitions, generations, and occurrence IDs. Jidoka stores the next UTC
occurrence and leases due work. The Timer delivery adapter starts a durable
Background Run. That run delivers the Signal through the public Agent API.
The Timer delivery key is also the product run idempotency key. A callback
retry returns the same completed run instead of delivering the Agent Signal a
second time.

A completed run advances a recurring schedule or removes a delayed schedule.
A failed or incomplete run releases the lease without advancing the
occurrence. An expired lease retries the same occurrence. The saved
`Jido.Plugin.Timer.status/2` value describes only the stored Timer definition.
An `:active` definition does not prove that an external delivery succeeded.

Cron definitions and one-shot delays use the external delivery adapter. The
adapter rejects fixed-delay interval definitions because external interval
delivery does not yet have a stateful delivery contract. This is a clean
runtime behavior change. Existing schedule rows keep their current schema and
are delivered through Background Runs after this version starts.

Hibernate and Thaw do not change schedule rows. A disabled or reset-pending
Agent does not wake. Enable applies the configured `:fire_once` or `:skip`
misfire policy. Definition reset reconciles recurring Timer state. Archive
deletes all schedule rows for the Agent.

## Agent Inbox boundary

An Inbox row uses the Agent ID as its primary key. Inbox Item identity
is unique for one Agent, Signal source, and Signal ID. The item keeps
the complete structured CloudEvent map. Do not store an ingress token in an
item, lifecycle entry, log, or audit result.

The current item and lease fields on the Inbox row serialize consumption for
one Agent. PostgreSQL uses row locks and `SKIP LOCKED`. Desktop uses
its single database writer. An expired lease returns the item to `available`.
A completed item remains available for operations and audit until a future
retention policy removes it.

The Inbox Delivery Coordinator polls active Inboxes and sleeps when no Inbox
has pending work. A new item, resume, or retry wakes it. It resumes an unexpired
claim after a process restart. Each claimed item uses
`inbox-item:<inbox-item-id>` as the durable Agent Operation idempotency key.
The operation is acknowledged before the Inbox claim is settled. If the
coordinator stops between these writes, the next worker reads the acknowledged
operation and settles the same claim without another Agent mutation.

An item for a disabled or temporarily unavailable Agent returns to
`available` with a retry time. A terminal failed Agent Operation moves the item
to `dead_letter`. An operator can retry or discard that item.

The Inbox does not have a database foreign key to `jidoka_agents`. That table
is a rebuildable Agent projection. A projection rebuild must not
delete buffered Signals. The Agent archive command explicitly deletes
its Inbox and the Inbox child rows.

The version fields are not interchangeable:

- `stream_version` is the Agent event sequence and the value for
  `expected_stream_version` checks.
- `definition_version` is the canonical Agent document sequence.
- The Agent document `"version"` selects its JSON format.
- Agent event `event_version` selects the event payload format. Event
  `subject_version` stores the stream position.
- Jido Agent `vsn`, nested checkpoint `version`, outer persistence record
  `format`, and persistence `revision` are Jido values. They are not Agent
  versions.

The audit reports Agent, event, and checkpoint counts and digests. It never
reports Agent documents, credentials, or checkpoint bytes.

## Session definition boundary

Each new Session stores `agent_id`, `agent_stream_version`, and
`agent_definition_version`. The stream version is the exact Agent head at
Session creation. The definition version is the durable conversation boundary.
Lifecycle events can increase the Agent stream version without invalidating the
Session. A definition revision or restore changes the definition version and
prevents a later message from using the old Session with the new Agent.

`closed_at` is null only for an open Session. `close_session/1` records one
terminal time and is idempotent. Messages keep their foreign key to the Session
and are deleted only when the Session is deleted. Sessions do not use a foreign
key to the active Agent projection because projection rebuild and Agent archive
can remove and recreate that row. The Agent event history remains the durable
source for the recorded versions.

## Server fresh install

Use this order:

1. Build the Server artifact with `MIX_TARGET=server MIX_ENV=prod`.
2. Select a new, empty PostgreSQL database. Do not reuse a database that has a
   prior product schema.
3. Run `bin/migrate`.
4. Run `bin/schema_check`.
5. Start the Server release.
6. Create and start one Agent through the public API.
7. Run `bin/audit`. Save the redacted JSON output.

For local development, use a new `JIDOKA_DATABASE` value. If you choose to
reuse a name, stop Jidoka, save any data that you need, drop the database, create
it again, and run the base migration. The application does not convert old
rows.

## Desktop start, backup, and restore

Start the packaged Desktop release through `bin/desktop`. The launcher creates
the data directory, runs the packaged migrations, and then starts the
application. The SQLite Repo uses `pool_size: 1`. Run only one Desktop
application against a data directory. The launcher holds one data-root lock
through migration and the full application lifetime. Desktop migration and
restore commands use the same lock and fail before database access when another
process owns it.

When a Desktop migration is pending, the migration service checks the source,
checks free space, checkpoints Turso, copies the encrypted database file while
it holds the only Repo connection, and validates the backup with a separate
read-only connection. It then applies the migration. It never overwrites an
earlier backup.

An existing Desktop database with a prior table layout is not valid for this
version. Stop Jidoka and save any data that you need. Then remove the old
`$JIDO_HOME/state/jidoka.sqlite3` file and its `-wal` and `-shm` sidecar files.
Also remove any `-tshm` or `.db-log` file, or select a new `JIDO_HOME`. Start
`bin/desktop` to create the final Agent schema.

## Definition reset recovery

A reset revision or restore first saves the new Agent definition with
`definition_status: :reset_pending`. The Agent is disabled and unavailable in
this state. Jido then replaces its own inactive checkpoint. Jidoka finally
saves `agent.definition_prepared` and changes the definition status to
`:ready`.

If the command returns `agent_definition_reset_pending`, record the returned
Agent ID, current `stream_version`, and reason. Keep Jidoka and the checkpoint
store available. Retry the same definition command with `state_policy: :reset`
and the returned value as `expected_stream_version`. A retry can safely repeat
checkpoint replacement or only finish the Agent event. Do not enable, revise
to a different document, change activation, archive, or edit checkpoint bytes
while the definition is pending.

## Runtime hibernation

Hibernate checkpoints and stops an enabled Agent in the Agent pool. Thaw or an
Agent call restores it. Hibernate and Thaw do not change Agent events,
`stream_version`, or `definition_version`.

There is no separate runtime target or hibernation marker. When an enabled
Agent has a checkpoint but no live pool registration, Runtime reports it as
hibernated. Reconciliation starts eager Agents and leaves lazy Agents inactive.
Do not use a backup or audit result as proof that an Agent is currently
hibernated.

Create an additional backup while Jidoka is stopped:

```sh
bin/backup
```

Restore only after the Jidoka application and Repo are stopped:

```sh
bin/restore /absolute/path/to/jidoka-backup.sqlite3
```

The restore command refuses an application or Repo that is running in its VM.
It also refuses a data root that another process has locked. It first copies the
backup to a staging file and validates its current migration, columns, indexes,
and constraints. It moves the current database, WAL, shared-memory, and Turso
log files to a quarantine directory. It then installs and validates the staged
database. If installation validation fails, it restores the quarantined
database set.

A Desktop SQL backup contains the database file, including encrypted provider
and storage credential rows. It does not contain logs, SeaweedFS object data,
Keychain keys, or another backup set. Keep a copy outside `JIDO_HOME`.
Desktop-to-Server transfer and synchronization are not supported.

## Evidence record

Record these values for a qualified release:

- Artifact version and SHA-256 digest.
- Compiled target.
- Backup identity, digest, and isolated restore result.
- Migration versions and schema fingerprint.
- Agent, event, and checkpoint counts.
- Agent, event, replay, and exact checkpoint-field digests.
- Runtime readiness and enabled-Agent count.

For Desktop, also record the canonical data root, source integrity, backup path,
proof that the application and Repo were stopped for restore, the staged restore
result, and the restart result.
Do not put credentials, Agent documents, or checkpoint bytes in evidence.

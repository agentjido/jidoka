# Storage operations

Jidoka has two fixed release targets. A running release cannot change its data
store.

| Target | Build input | Repo | Durable database |
| --- | --- | --- | --- |
| Server | `MIX_TARGET=server` | `Jidoka.Repo.Postgres` | PostgreSQL |
| Desktop | `MIX_TARGET=desktop` | `Jidoka.Repo.Sqlite` | `$JIDO_HOME/state/jidoka.sqlite3` |

Development and test use the Desktop target when `MIX_TARGET` is not set. This
default supports a checkout that can run without PostgreSQL. Set
`MIX_TARGET=server` to use PostgreSQL during local work. Production builds must
set `MIX_TARGET` to `server` or `desktop`.

The build target is fixed in the release. Release commands find the one
packaged release executable. The default Desktop home is `~/.jido`. Actor
definitions and events use Ash. Jido checkpoint bytes use the official AshJido
persistence adapter against the same selected Repo.

Jido owns checkpoint keys, bytes, formats, revisions, validation, replacement,
and compare-and-swap writes. Jidoka owns Actor documents, Actor events, and the
durable definition workflow status. Jidoka does not decode or change Jido
checkpoint records. A storage operator must not use Actor rows to infer or
replace checkpoint state.

## Schema authority

The current schema is a clean break for an unreleased product. A valid database
has these durable tables:

- `jidoka_actors`
- `jidoka_actor_events`
- `jidoka_sessions`
- `jidoka_messages`
- `jido_persistence_records`

The product does not support the old Agent-named product tables or an earlier
Actor table layout. Do not start this version with an old Actor database. Do
not restore a backup that lacks `stream_version`, `definition_version`, or
`definition_status`. Apply all packaged migrations before startup. Schema
checks fail closed when a completed migration set does not match the current
catalog.

The data has three authorities:

- Stored data is the canonical Actor document, stream version, definition
  version, definition status, enabled intent, and activation intent in the
  Actor tables.
- Derived data is the rebuildable public contract, operations, Jido definition,
  and initial runtime state. It has no table.
- Runtime data is the observed Jido Agent pool membership, process state, user
  state, errors, and checkpoints. Jido owns it.
- Session data stores one Actor identity, the Actor stream version at Session
  creation, the owning Agent definition version, the open or closed boundary,
  and ordered Messages.

The version fields are not interchangeable:

- `stream_version` is the Actor event sequence and the value for
  `expected_stream_version` checks.
- `definition_version` is the canonical Actor document sequence.
- The Actor document `"version"` selects its JSON format.
- Actor event `event_version` selects the event payload format. Event
  `subject_version` stores the stream position.
- Jido Agent `vsn`, nested checkpoint `version`, outer persistence record
  `format`, and persistence `revision` are Jido values. They are not Actor
  versions.

The audit reports Actor, event, and checkpoint counts and digests. It never
reports Actor documents, credentials, or checkpoint bytes.

## Session definition boundary

Each new Session stores `actor_id`, `actor_stream_version`, and
`actor_definition_version`. The stream version is the exact Actor head at
Session creation. The definition version is the durable conversation boundary.
Lifecycle events can increase the Actor stream version without invalidating the
Session. A definition revision or restore changes the definition version and
prevents a later message from using the old Session with the new Agent.

`closed_at` is null only for an open Session. `close_session/1` records one
terminal time and is idempotent. Messages keep their foreign key to the Session
and are deleted only when the Session is deleted. Sessions do not use a foreign
key to the active Actor projection because projection rebuild and Actor archive
can remove and recreate that row. The Actor event history remains the durable
source for the recorded versions.

## Server fresh install

Use this order:

1. Build the Server artifact with `MIX_TARGET=server MIX_ENV=prod`.
2. Select a new, empty PostgreSQL database. Do not reuse a database that has an
   old Agent schema or an earlier Actor schema.
3. Run `bin/migrate`.
4. Run `bin/schema_check`.
5. Start the Server release.
6. Create and start one Actor through the public API.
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

An existing Desktop database with old Agent tables is not valid for this
version. An earlier Actor database is also not valid when it lacks the current
version and definition status fields. Stop Jidoka and save any data that you
need. Then remove the old `$JIDO_HOME/state/jidoka.sqlite3` file and its `-wal`
and `-shm` sidecar files. Also remove any `-tshm` or `.db-log` file, or select a
new `JIDO_HOME`. Start `bin/desktop` to create the final Actor schema.

## Definition reset recovery

A reset revision or restore first saves the new Actor definition with
`definition_status: :reset_pending`. The Actor is disabled and unavailable in
this state. Jido then replaces its own inactive checkpoint. Jidoka finally
saves `actor.definition_prepared` and changes the definition status to
`:ready`.

If the command returns `actor_definition_reset_pending`, record the returned
Actor ID, current `stream_version`, and reason. Keep Jidoka and the checkpoint
store available. Retry the same definition command with `state_policy: :reset`
and the returned value as `expected_stream_version`. A retry can safely repeat
checkpoint replacement or only finish the Actor event. Do not enable, revise
to a different document, change activation, archive, or edit checkpoint bytes
while the definition is pending.

## Runtime hibernation

Hibernate checkpoints and stops an enabled Actor in the Agent pool. Thaw or an
Actor call restores it. Hibernate and Thaw do not change Actor events,
`stream_version`, or `definition_version`.

There is no separate runtime target or hibernation marker. When an enabled
Actor has a checkpoint but no live pool registration, Runtime reports it as
hibernated. Reconciliation starts eager Actors and leaves lazy Actors inactive.
Do not use a backup or audit result as proof that an Actor is currently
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

A Desktop backup contains the database file, including encrypted provider
credential rows. It does not contain logs, external files, either Keychain key,
or another backup set. Keep a copy outside `JIDO_HOME`. Desktop-to-Server
transfer and synchronization are not supported.

## Evidence record

Record these values for a qualified release:

- Artifact version and SHA-256 digest.
- Compiled target.
- Backup identity, digest, and isolated restore result.
- Migration versions and schema fingerprint.
- Actor, event, and checkpoint counts.
- Actor, event, replay, and exact checkpoint-field digests.
- Runtime readiness and enabled-Actor count.

For Desktop, also record the canonical data root, source integrity, backup path,
proof that the application and Repo were stopped for restore, the staged restore
result, and the restart result.
Do not put credentials, Actor documents, or checkpoint bytes in evidence.

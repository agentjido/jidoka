# Storage operations

Jidoka has two fixed release targets. A running release cannot change its data
store.

| Target | Build input | Repo | Durable database |
| --- | --- | --- | --- |
| Server | `MIX_TARGET=server` | `Jidoka.Repo` | PostgreSQL |
| Desktop | `MIX_TARGET=desktop` | `Jidoka.SqliteRepo` | `$JIDO_HOME/state/jidoka.sqlite3` |

Set `JIDOKA_TARGET` to the target name when you run a release. Jidoka rejects a
different value before the Repo starts. The default Desktop home is `~/.jido`.
Actor definitions and events use Ash. Jido checkpoint bytes use the official
AshJido persistence adapter against the same selected Repo.

## Schema authority

The current schema is a clean break for an unreleased product. A valid database
has these durable tables:

- `jidoka_actors`
- `jidoka_actor_events`
- `jido_persistence_records`

The product does not support the old Agent-named product tables. There is no
rename migration or data conversion. Do not start this version with an old
database. Do not restore a backup that contains only the old Agent tables.

The data has three authorities:

- Stored data is the canonical Actor document, projection version, enabled
  intent, and activation intent in the Actor tables.
- Derived data is the rebuildable public contract, operations, Jido definition,
  and initial runtime state. It has no table.
- Runtime data is the observed Jido topology membership, process state, user
  state, errors, and checkpoints. Jido owns it.

The audit reports Actor, event, and checkpoint counts and digests. It never
reports Actor documents, credentials, or checkpoint bytes.

## Server fresh install

Use this order:

1. Build the Server artifact with `MIX_TARGET=server MIX_ENV=prod`.
2. Select a new, empty PostgreSQL database. Do not reuse a database that has the
   old Agent tables.
3. Run `JIDOKA_TARGET=server bin/migrate`.
4. Run `JIDOKA_TARGET=server bin/schema_check`.
5. Start the Server release.
6. Create and start one Actor through the public API.
7. Run `JIDOKA_TARGET=server bin/audit`. Save the redacted JSON output.

For local development, use a new `JIDOKA_DATABASE` value. If you choose to
reuse a name, stop Jidoka, save any data that you need, drop the database, create
it again, and run the base migration. The application does not convert old
rows.

## Desktop start, backup, and restore

Start the packaged Desktop release through `bin/desktop`. The launcher creates
the data directory, runs the packaged migrations, and then starts the
application. The SQLite Repo uses `pool_size: 1`. Run only one Desktop
application against a data directory.

When a Desktop migration is pending, the migration service checks the source,
checks free space, creates a new `VACUUM INTO` backup, validates the backup with
a separate read-only connection, and then applies the migration. It never
overwrites an earlier backup.

An existing Desktop database with old Agent tables is not valid for this
version. Stop Jidoka and save any data that you need. Then remove the old
`$JIDO_HOME/state/jidoka.sqlite3` file and its `-wal` and `-shm` sidecar files,
or select a new `JIDO_HOME`. Start `bin/desktop` to create the final Actor
schema.

Create an additional backup while Jidoka is stopped:

```sh
JIDOKA_TARGET=desktop bin/backup
```

Restore only after the Jidoka application and Repo are stopped:

```sh
bin/restore /absolute/path/to/jidoka-backup.sqlite3
```

The restore command refuses an application or Repo that is running in its VM.
It first copies the backup to a staging file and validates it. It moves the
current database, WAL, and shared-memory files to a quarantine directory. It
then installs and validates the staged database. If installation validation
fails, it restores the quarantined database set.

A Desktop backup contains the SQLite database only. It does not contain logs,
external files, credentials, or another backup set. Keep a copy outside
`JIDO_HOME`. Desktop-to-Server transfer and synchronization are not supported.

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
Do not put credentials, Agent documents, or checkpoint bytes in evidence.

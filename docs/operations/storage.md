# Storage operations

Jidoka has two fixed release targets. A running release cannot change its data
store.

| Target | Build input | Repo | Durable database |
| --- | --- | --- | --- |
| Server | `MIX_TARGET=server` | `Jidoka.Repo.Postgres` | PostgreSQL |
| Desktop | `MIX_TARGET=desktop` | `Jidoka.Repo.Sqlite` | `$JIDOKA_HOME/state/jidoka.sqlite3` |

If your launch configuration sets `JIDO_HOME`, set `JIDOKA_HOME` to the
same directory before you start the new release or run its maintenance commands.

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
$JIDOKA_HOME/stores/seaweedfs
```

The Desktop data-root lifecycle is:

```text
$JIDOKA_HOME/
  state/jidoka.sqlite3
  state/jidoka.history.sqlite3
  realms/
  stores/seaweedfs/
  cache/lumis/
  backups/
```

Do not remove `stores/seaweedfs` while object references remain in SQL. The
current SQLite backup command does not include SeaweedFS object data. A full
Desktop recovery set must keep the SQL backup, the SeaweedFS data, and the
required Keychain keys together.

Realm definitions are part of the SQL backup. Back up the `realms/`
directory with the database to preserve Realm files. On a packaged Server,
set `JIDOKA_HOME` to a persistent directory before opening local Realms.

Local development uses PostgreSQL by default. `mix setup` creates and
migrates `jidoka_dev`. Standard Mix tests use SQLite. Production builds must
set `MIX_TARGET` to `server` or `desktop`.

The build target is fixed in the release. Release commands find the one
packaged release executable. The default Desktop home is `~/.jido`. Agent
definitions use Ash. Jido checkpoint bytes use the official AshJido
persistence adapter against the same selected Repo.

## Agent Turn history

Jidoka copies text from successful Chat Turns after it saves the Session and
publishes the reply. The history includes the triggering message, assistant
text, tool results, and the IDs for the saved Turn. The worker catches up on
existing completed Turns and retries interrupted writes. History can lag the
Chat reply.

Desktop keeps the copy in a separate SQLite file with its own connection.
The packaged application derives a history encryption key from the Desktop
database key. Server keeps the copy in
`jidoka_history_entries` in the existing PostgreSQL database. The original
Session blocks remain in the selected checkpoint database.

Jidoka Link publishes `chat.turns.search` and `chat.turns.read`. Grant each
operation for the room that its client needs. The room owner can read entries
for that room. An Agent can read its own entries while it has access to that
room. The Operator can use both queries through Lua in the owner's private
Chat. Search matches literal text. A room-wide search checks the 2,000 most
recent entries in the room. Set an Agent ID to search the full history of
that Agent in the room. Read returns text in Session order and provides a
byte cursor for long results.

The private Operator repair tool can give one short-lived Agent access to up
to three selected entries. It checks room membership and the exact Session,
Turn, and sequence on each read. A selected entry can return up to 1,024 bytes
and a cursor if more text is available. The Operator can use its normal read
operation to get the rest. The child receives no room membership or Link
grant. Its Session stays out of Chat history. A checkpoint marker prevents
a second handoff from starting for the same Operator Turn after a retry.

## Schema authority

`jidoka_agent_revision` stores one canonical Jidoka document per
Agent and revision. The primary key is `(agent_id, version)`. The latest
revision is the current definition. A restore can record an earlier revision
as its source.

Use a fresh database for this schema. Release startup rejects the previous
Agent schema. The migration ledger and startup check verify the revision
table, primary key, and constraints.

The release audit reports definition and revision counts and a digest of the
current definitions. The database backup can also contain credential rows,
stored chat records, and Jido checkpoint bytes.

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
`$JIDOKA_HOME/state/jidoka.sqlite3` file and its `-wal` and `-shm` sidecar files.
Also remove any `-tshm` or `.db-log` file. Move the history file and its sidecar files with the old database,
or select a new `JIDOKA_HOME`. Start
`bin/desktop` to create the final Agent schema.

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
and constraints. It moves the current database, WAL, shared-memory, Turso
log files, and SQLite history files to a quarantine directory. It then installs
and validates the staged database. The worker rebuilds the history file from
completed Turns in the restored database. If installation validation fails,
it restores the quarantined database set.

A Desktop SQL backup contains the database file, including encrypted provider
and storage credential rows. It does not contain logs, SeaweedFS object data,
Keychain keys, or another backup set. Keep a copy outside `JIDOKA_HOME`.
Desktop-to-Server transfer and synchronization are not supported.

## Evidence record

Record these values for a qualified release:

- Artifact version and SHA-256 digest.
- Compiled target.
- Backup identity, digest, and isolated restore result.
- Migration versions and schema fingerprint.
- Agent definition, revision, and checkpoint counts.
- Current definition and checkpoint digests.

For Desktop, also record the canonical data root, source integrity, backup path,
proof that the application and Repo were stopped for restore, the staged restore
result, and the restart result.
Do not put credentials, Agent documents, or checkpoint bytes in evidence.
## Agent Runtime cutover

The Runtime migrations add columns to the Inbox and Session tables on both
storage targets. Back up the database and check the record counts, Inbox item
IDs, Session transcripts, and ingress tokens on a stopped copy. An Inbox item
with no sequence is a legacy item. Runtime holds legacy items that have no
terminal result and keeps the existing receipts readable. Legacy Sessions stay
readable and can close. A new message requires a managed Session.

Runtime uses the `jidoka/runtime/v1` checkpoint namespace. The previous
namespace and Session Request rows remain in storage. Keep legacy delivery
paused until the maintainer decides the disposition of each item.

Enable Runtime on one node per database. Set `JIDOKA_RUNTIME_ENABLED=false`
on other nodes and during rollout checks. Those nodes can accept work and read
durable receipts. The enabled node runs the Agent instances and delivers the
queued work. Change the designated node only after the former node stops.

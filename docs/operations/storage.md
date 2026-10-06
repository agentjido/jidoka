# Storage operations

Jidoka has two fixed release targets. A running release cannot change its data
store.

| Target | Build input | Repo | Durable database |
| --- | --- | --- | --- |
| Server | `MIX_TARGET=server` | `Jidoka.Repo` | PostgreSQL |
| Desktop | `MIX_TARGET=desktop` | `Jidoka.SqliteRepo` | `$JIDO_HOME/state/jidoka.sqlite3` |

Set `JIDOKA_TARGET` to the target name when you run a release. Jidoka rejects a
different value before the Repo starts. The default Desktop home is `~/.jido`.
Agent definitions and events use Ash. Jido checkpoint bytes use the official
AshJido persistence adapter against the same selected Repo.

## Server install and upgrade

The first Ash release uses the existing PostgreSQL migration and tables. Do not
generate or apply new product-table DDL for the first cutover.

Use this order:

1. Build the Server artifact with `MIX_TARGET=server MIX_ENV=prod`.
2. Stop traffic and all old Ecto writers.
3. Create a `pg_dump` backup. Restore it into a separate PostgreSQL database and
   verify that the restored database starts.
4. Run `JIDOKA_TARGET=server bin/migrate`.
5. Run `JIDOKA_TARGET=server bin/schema_check`.
6. Start one new node outside traffic.
7. Run `JIDOKA_TARGET=server bin/audit`. Save the redacted JSON output.
8. Compare the migration ledger, row counts, event continuity, replay digest,
   and checkpoint digest with the rehearsal evidence.
9. Open limited normal traffic. Verify one legitimate create and start.
10. Observe at least 30 minutes and 100 Agent storage operations before full
    traffic opens.

The audit is read-only. It emits counts and digests. It does not emit database
credentials, Agent documents, or checkpoint bytes.

### Server no-go conditions

Do not open or expand traffic when any item below occurs:

- An old Ecto writer is still running.
- The backup restore test failed.
- The catalog or migration ledger changed outside the approved migration.
- An event gap, replay difference, or checkpoint digest difference exists.
- An Ash, SQL transaction, uniqueness, deadlock, checkpoint compare-and-swap,
  topology reconciliation, or duplicate start-event error occurs.
- Save, start, get, or list p95 time is more than two times the rehearsal
  baseline or exceeds the public request timeout.

Code-only rollback is safe before the first Ash write. After the first Ash write,
use code-only rollback only when the exact backward-write fixture passed. If it
did not pass, restore the tested PostgreSQL backup and state that writes after
the recovery point are lost.

## Desktop start, backup, and restore

Start the packaged Desktop release through `bin/desktop`. The launcher creates
the data directory, runs the packaged migrations, and then starts the
application. The SQLite Repo uses `pool_size: 1`. Run only one Desktop
application against a data directory.

When a Desktop migration is pending, the migration service checks the source,
checks free space, creates a new `VACUUM INTO` backup, validates the backup with
a separate read-only connection, and then applies the migration. It never
overwrites an earlier backup.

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
- Traffic-stop time and proof that old writers stopped.
- Backup identity, digest, and isolated restore result.
- Migration versions and schema fingerprint.
- Agent, event, and checkpoint counts.
- Agent, event, replay, and exact checkpoint-field digests.
- Readiness and enabled-Agent count.
- Limited-traffic start time, end time, operation count, errors, and p95 times.
- Traffic-open time or the no-go reason.

For Desktop, also record the canonical data root, source integrity, backup path,
proof that the application and Repo were stopped for restore, the staged restore
result, and the restart result.
Do not put credentials, Agent documents, or checkpoint bytes in evidence.

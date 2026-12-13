# Storage

[Step 3](README.md#implementation-order) · `jidoka-e5x.3` · Research `jidoka-lgq.12`

**Prove the storage boundary before adding request identity.**

[SessionStore](../../../lib/jidoka/runtime/session_store.ex#L503) writes the block, optional index and head in one [transaction](../../../lib/jidoka/storage/checkpoints.ex#L15). Keep these records. Any pending identity from [Turns](turns.md) must remain invisible to completed history. Include its final transition in the same commit.

**Check** the [rollback fixture](../../../test/jidoka/runtime_session_store_test.exs#L45) on SQLite and PostgreSQL. Rotate an existing head token without changing bytes. Attempt a stale append, then prepare again and retry. Restore an authentic synthetic pre-upgrade fixture and page with its original cursor.

**Pass** when the conflict leaves every record and token unchanged, emits no notification and the retry creates one visible result. Keep a compatible backup. [Older Jido readers](https://github.com/agentjido/jido/blob/c3d6da00574f0c94211d612764a3b4f3f4933f88/guides/storage/persistence-storage-model.md#L279) cannot read the new fact index.

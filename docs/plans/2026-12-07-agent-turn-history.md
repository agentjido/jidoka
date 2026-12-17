# Search Agent Turn history

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

Give an Agent a way to find an earlier tool result and read the saved entries around it. The first caller is the Operator in the owner's private Chat. Publish the same queries to authorized Link clients.

1. Implement the history store. Keep the database driver private to Storage. Use a separate encrypted SQLite file on Desktop and the existing PostgreSQL Repo on Server. Verify text search, ordered reads, repeat writes, and reopen behavior.
2. Save committed Chat Turns. Use successful, completed reply work as the durable queue. Read the saved Session block by Turn ID. Record completion after the history write succeeds. Backfill existing complete reply work with the same path.
3. Publish room-scoped search and read queries. Use the public Jidoka API for authorization, then reuse the Operator's existing Lua call. Test a real Operator tool call and Link requests with and without the correct grants.
4. Verify and deliver. Recover an exact tool result after Session rollover and database reopen. Simulate a worker restart between store write and queue acknowledgment. Run project checks on the isolated checkout. Apply the verified change to the original checkout for review.

Keep original Session bytes during this first release. This gives the worker a source to rebuild the Desktop history file. A later change can move closed Session blocks after archive-aware restore and backup checks pass.

Do not copy model request snapshots, tool arguments, or attachment bytes into the recall index. Save the permitted transcript text, tool results, and source identifiers needed to show where each result came from.

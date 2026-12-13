# Realms

[Step 6](README.md#implementation-order) · `jidoka-e5x.6` · Research `jidoka-lgq.7`

**Prove when file access changes.**

[Realm](../../../lib/jidoka/realm.ex#L94) applies profile edits to future opens and bindings. The [Local provider](../../../lib/jidoka/realm/provider/local.ex#L39) combines definition and profile grants. The [archive test](../../../test/jidoka/realm_test.exs#L114) verifies an existing writer after archive.

**Check** two disposable Realms with live writers. Restrict one named profile to read-only. Archive the other. Try each existing writer, a new open and a fresh binding. Close, restore and compare the exact file contents.

**Pass** when prior handles follow the documented lifetime, new grants respect read-only access and archive blocks new opens and bindings. Keep this test-only if confirmed. Immediate revocation requires a separate decision about pending writes.

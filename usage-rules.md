# Jidoka usage rules

- Use `Jidoka` for Agent definitions, Chat, and other product operations. Use
  `JidokaLink` for Link clients. Treat Ash resources and web internals as
  implementation details.
- Start `Jidoka.Supervisor` in the host supervision tree. Add
  `JidokaWeb.Routes.jidoka_routes/2` to the host router when the host serves
  Jidoka's web UI. Follow the [Phoenix installation guide](docs/operations/embedded.md)
  for identity, LiveView, and configuration.
- For a new Ash host, set `config :jidoka, repo: MyApp.Repo`. Start the host
  AshPostgres Repo before Jidoka. Keep existing dedicated Repo settings. Pin the
  `Jidoka.Migrator.up/1` and `down/1` versions in the host migration. Back up
  the database and its matching vault key before a rollback.
- Keep external Agent IDs and catalog references as strings. Use the public
  Jido v3 definition and codec APIs for Agent definitions.

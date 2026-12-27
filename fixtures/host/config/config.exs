import Config

config :ash, default_string_length_count: :codepoints
config :pickle, ecto_repos: [Pickle.Repo], ash_domains: [Pickle.Domain]

database = [
  hostname: "localhost",
  username: "postgres",
  password: "postgres",
  database: "jidoka_pickle_#{config_env()}#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox
]

config :pickle, Pickle.Repo, Keyword.put(database, :migration_primary_key, type: :binary_id)

case System.get_env("PICKLE_MODE", "shared") do
  "shared" ->
    config :jidoka, repo: Pickle.Repo

  "dedicated" ->
    config :jidoka,
           Jidoka.Repo.Postgres,
           Keyword.put(database, :migration_source, "jidoka_schema_migrations")

  "schema" ->
    config :jidoka,
           Jidoka.Repo.Postgres,
           Keyword.put(database, :parameters, search_path: "jidoka,public")
end

config :jidoka, jido_enabled: false

atoms =
  ~w(resource fsm definition_vsn initial terminal transitions from route to queued run done reset result)a

targets = [
  {"plugin", AshJido.State},
  {"plugin", Jido.Plugin.FSM},
  {"atom", Pickle.Job},
  {"action", Pickle.JobResult}
]

entries =
  for {kind, target} <- targets ++ Enum.map(atoms, &{"atom", &1}) do
    id = "pickle/" <> Atom.to_string(target)
    %{id: id, vsn: 1, kind: kind, target: target, label: id, description: nil}
  end

config :jidoka, Jidoka.Agents, entries: entries

config :jidoka, Jidoka.Vault, key: :binary.copy(<<42>>, 32)
config :swoosh, :api_client, false
config :logger, level: :warning

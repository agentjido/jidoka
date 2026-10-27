import Config

config :jidoka, load_seeds: false
config :jidoka, reconcile_runtime: false
config :ash, :disable_async?, true
config :jidoka, Jidoka.Credentials.Vault, key: :binary.copy(<<23>>, 32)
config :bcrypt_elixir, log_rounds: 1

# Configure the selected database.
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
case System.get_env("MIX_TARGET", "host") do
  target when target in ["host", "server"] ->
    config :jidoka, Jidoka.Repo.Postgres,
      username: "postgres",
      password: "postgres",
      hostname: "localhost",
      database: "jidoka_test#{System.get_env("MIX_TEST_PARTITION")}",
      pool: Ecto.Adapters.SQL.Sandbox,
      pool_size: System.schedulers_online() * 2

  "desktop" ->
    database =
      Path.expand(
        "../tmp/jidoka_test#{System.get_env("MIX_TEST_PARTITION")}.sqlite3",
        __DIR__
      )

    config :jidoka, Jidoka.Repo.Sqlite,
      database: database,
      pool_size: 1,
      timeout: 15_000,
      default_transaction_mode: :immediate,
      busy_timeout: 20_000
end

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :jidoka, JidokaWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "EWfs+3WM5s9WgfrWO3gjprR/du5qoikF2VXIBOrBqwckjK9tH1KuQhDXy1kfjTjZ",
  server: false

# In test we don't send emails
config :jidoka, Jidoka.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

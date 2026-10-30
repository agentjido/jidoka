import Config

secret_key_base = "EWfs+3WM5s9WgfrWO3gjprR/du5qoikF2VXIBOrBqwckjK9tH1KuQhDXy1kfjTjZ"

config :jidoka, :authentication_signing_secret, secret_key_base

config :jidoka, load_development_seed: false
config :jidoka, reconcile_runtime: false
config :jidoka, Jidoka.Agents.ScheduleCoordinator, enabled: false
config :jidoka, dev_routes: true
config :ash, :disable_async?, true
config :jidoka, Jidoka.Vault, key: :binary.copy(<<23>>, 32)
config :bcrypt_elixir, log_rounds: 1

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :jidoka, JidokaWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: secret_key_base,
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

import Config

secret_key_base = "EWfs+3WM5s9WgfrWO3gjprR/du5qoikF2VXIBOrBqwckjK9tH1KuQhDXy1kfjTjZ"
config :jidoka, reconcile_runtime: false
config :jidoka, Jidoka.Agents.ScheduleCoordinator, enabled: false
config :jidoka, Jidoka.Ingress.DeliveryCoordinator, enabled: false
config :jidoka, Jidoka.Sessions.RecoveryCoordinator, enabled: false
config :jidoka, Jidoka.Chat.RecoveryCoordinator, enabled: false
config :jidoka, Jidoka.Runs.RecoveryCoordinator, enabled: false
config :jidoka, dev_routes: true
config :ash, :disable_async?, true
config :jidoka, Jidoka.Vault, key: :binary.copy(<<23>>, 32)
config :bcrypt_elixir, log_rounds: 1

config :jidoka, Jidoka.Capabilities.Catalog,
  entries: %{
    {"tests/actions/arm-schedule", 1} => {:action, JidokaTest.Actions.ArmSchedule},
    {"tests/actions/versioned", 1} => {:action, JidokaTest.Actions.VersionedOne},
    {"tests/actions/versioned", 2} => {:action, JidokaTest.Actions.VersionedTwo}
  }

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

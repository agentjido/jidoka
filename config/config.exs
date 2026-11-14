# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

build_target =
  case {config_env(), config_target()} do
    {env, :host} when env in [:dev, :test] ->
      :desktop

    {:prod, :host} ->
      raise "MIX_TARGET must be desktop or server for a production build"

    {_env, target} when target in [:desktop, :server] ->
      target

    {_env, target} ->
      raise "unsupported MIX_TARGET=#{inspect(target)}; expected desktop or server"
  end

authentication_profile =
  case build_target do
    :desktop -> :desktop
    :server -> :hosted
  end

storage =
  case build_target do
    :desktop ->
      %{
        target: :desktop,
        data_layer: AshSqlite.DataLayer,
        repo: Jidoka.Repo.Sqlite,
        migration_path: "priv/repo/sqlite/migrations",
        snapshot_path: "priv/repo/sqlite/resource_snapshots",
        release: :jidoka_desktop
      }

    :server ->
      %{
        target: :server,
        data_layer: AshPostgres.DataLayer,
        repo: Jidoka.Repo.Postgres,
        migration_path: "priv/repo/postgres/migrations",
        snapshot_path: "priv/repo/postgres/resource_snapshots",
        release: :jidoka_server
      }
  end

config :jidoka,
  authentication: %{profile: authentication_profile},
  storage: storage,
  filesystems: %{
    workspace: %{adapter: Jido.VFS.Adapter.InMemory, adapter_opts: []}
  },
  ash_domains: [
    Jidoka.Accounts.Domain,
    Jidoka.Agents.Domain,
    Jidoka.Chat.Domain,
    Jidoka.Inference.Credentials.Domain,
    Jidoka.Ingress.Domain,
    Jidoka.Runs.Domain,
    Jidoka.Sessions.Domain,
    Jidoka.Settings.Domain,
    Jidoka.Storage.Credentials.Domain,
    Jidoka.Storage.Checkpoints.Domain
  ],
  ecto_repos: [storage.repo],
  generators: [timestamp_type: :utc_datetime]

config :jidoka, Jidoka.Storage.ObjectStore,
  backend: Jidoka.Storage.ObjectStore.Backend.VFS,
  backend_opts: [filesystem: :objects],
  key_prefix: "objects/sha256"

config :jidoka, Jidoka.Storage.S3, enabled: false

config :jidoka, storage.repo, priv: Path.dirname(storage.migration_path)

# Hibernate idle Agents after durable Timer state is saved.
config :jidoka, Jidoka.Jido,
  agent_server: [
    persistence: :inherit,
    idle_timeout: 60_000,
    idle_policy: :hibernate,
    plugin_runtime_options: [
      {Jido.Plugin.Timer, [delivery_adapter: Jidoka.Agents.ScheduleDispatcher]}
    ]
  ]

config :jidoka, Jidoka.Agents.Schedules,
  misfire_policy: :fire_once,
  retry_base_ms: 1_000,
  retry_max_ms: 60_000,
  max_attempts: 5

config :jidoka, Jidoka.Agents.ScheduleCoordinator,
  enabled: true,
  poll_interval: 1_000,
  lease_ms: 60_000,
  batch_size: 100

config :jidoka, Jidoka.Ingress.DeliveryCoordinator,
  enabled: true,
  poll_interval: 1_000,
  lease_ms: 60_000,
  batch_size: 100,
  operation_timeout: 55_000,
  operation_poll_interval: 25,
  retry_delay_ms: 1_000

config :jidoka, Jidoka.Sessions.RecoveryCoordinator,
  enabled: true,
  poll_interval: 1_000,
  batch_size: 25,
  timeout: 60_000

config :jidoka, Jidoka.Chat.RecoveryCoordinator,
  enabled: true,
  poll_interval: 1_000,
  batch_size: 25,
  timeout: 60_000

config :jidoka, Jidoka.Runs.RecoveryCoordinator,
  enabled: true,
  poll_interval: 1_000,
  batch_size: 25,
  timeout: 60_000

config :jidoka, Jidoka.Capabilities.Actions,
  test_timeout_ms: 5_000,
  test_max_concurrency: 4

config :ash, default_string_length_count: :codepoints

# Local execution providers can return model IDs that are not in the packaged
# catalog. Register the providers so LLMDB remains the model reference parser.
config :llm_db,
  custom: %{
    ollama: [name: "Ollama", base_url: "http://127.0.0.1:11434", models: %{}],
    vllm: [name: "vLLM", base_url: "http://127.0.0.1:8000", models: %{}]
  }

config :spark, :formatter,
  remove_parens?: true,
  "Ash.Domain": [],
  "Ash.Resource": [],
  "Jidoka.Storage.Resource": [
    type: Ash.Resource,
    extensions: [
      AshAuthentication,
      AshAuthentication.TokenResource,
      AshCloak,
      AshJido,
      AshPostgres.DataLayer,
      AshSqlite.DataLayer
    ]
  ]

# Jidoka owns model aliases and inference execution. Durable Settings values
# override these defaults. Process environment credentials take priority.
config :jidoka, Jidoka.Inference,
  aliases: %{
    fast: "anthropic:claude-haiku-4-5",
    capable: "openai:gpt-6.1-sol",
    thinking: "openai:gpt-6.1-sol",
    reasoning: "openai:gpt-6.1-sol",
    planning: "openai:gpt-6.1-sol",
    image: "openai:gpt-image-1",
    embedding: "openai:text-embedding-3-small"
  }

config :jido, ai_inference_client: Jidoka.Inference

# Configure the endpoint
config :jidoka, JidokaWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: JidokaWeb.ErrorHTML, json: JidokaWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Jidoka.PubSub,
  live_view: [signing_salt: "8+pkQi7H"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# MDEx uses Lumis to highlight fenced code blocks and structured documents.
config :mdex_native, syntax_highlighter: :lumis

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :jidoka, Jidoka.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  jidoka: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  jidoka: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix and redact secret-bearing parameters.
config :phoenix,
  json_library: Jason,
  filter_parameters: ["password", "token", "secret", "api_key"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"

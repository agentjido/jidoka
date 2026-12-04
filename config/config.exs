# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

if config_env() == :dev do
  config :git_hooks,
    auto_install: false,
    hooks: [commit_msg: [tasks: [{:cmd, "mix git_ops.check_message", include_hook_args: true}]]]

  config :git_ops,
    mix_project: Jidoka.MixProject,
    changelog_file: "CHANGELOG.md",
    repository_url: "https://github.com/agentjido/jidoka",
    manage_mix_version?: true,
    version_tag_prefix: "v",
    types: [
      feat: [header: "Features"],
      fix: [header: "Bug Fixes"],
      perf: [header: "Performance"],
      refactor: [header: "Refactoring"],
      build: [hidden?: true],
      chore: [hidden?: true],
      ci: [hidden?: true],
      docs: [hidden?: true],
      revert: [hidden?: true],
      style: [hidden?: true],
      test: [hidden?: true]
    ]
end

config :req_llm, load_dotenv: config_env() == :dev

build_target =
  case {config_env(), config_target()} do
    {:dev, :host} ->
      :server

    {:test, :host} ->
      :desktop

    {:prod, :host} ->
      raise "MIX_TARGET must be desktop or server for a production build"

    {_env, target} when target in [:desktop, :server] ->
      target

    {_env, target} ->
      raise "unsupported MIX_TARGET=#{inspect(target)}; expected desktop or server"
  end

authentication_profile =
  case {config_env(), config_target(), build_target} do
    {_, _, :desktop} -> :desktop
    {_, _, :server} -> :hosted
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
  autostart: true,
  auth_mail_from: "sign-in@jidoka.test",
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
    Jidoka.Inference.Usage.Domain,
    Jidoka.Realm.Domain,
    Jidoka.Settings.Domain,
    Jidoka.Storage.Credentials.Domain,
    Jidoka.Storage.Checkpoints.Domain
  ],
  ecto_repos: [storage.repo],
  generators: [timestamp_type: :utc_datetime]

config :jidoka, :link_middleware, [JidokaLink.Middleware.Logging]
config :jidoka, :link_clients, []
config :jidoka, :operator_link, JidokaLink

config :jidoka, Jidoka.Storage.ObjectStore,
  backend: Jidoka.Storage.ObjectStore.Backend.VFS,
  backend_opts: [filesystem: :objects],
  key_prefix: "objects/sha256"

config :jidoka, Jidoka.Storage.S3, enabled: false

config :jidoka, storage.repo, priv: Path.dirname(storage.migration_path)

config :ash, default_string_length_count: :codepoints

# Local execution providers can return model IDs that are not in the packaged
# catalog. Register the providers so LLMDB remains the model reference parser.
config :llm_db,
  custom: %{
    ollama: [name: "Ollama", base_url: "http://127.0.0.1:11434/v1", models: %{}],
    vllm: [name: "vLLM", base_url: "http://127.0.0.1:8000/v1", models: %{}],
    # Coding-agent CLIs that Jido Harness runs. Each has one model reference.
    claude_code: [
      name: "Claude Code",
      models: %{"default" => %{capabilities: %{chat: true, tools: %{enabled: true}}}}
    ],
    codex: [
      name: "Codex",
      models: %{"default" => %{capabilities: %{chat: true, tools: %{enabled: true}}}}
    ]
  }

config :req_llm, warn_unverified_models: false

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

# Let a local Jidoka UI checkout, set with JIDOKA_UI_LOCAL_PATH, resolve
# asset imports such as "jidoka_ui/priv/static/jidoka_ui.css".
asset_node_paths =
  [Path.expand("../deps", __DIR__), Mix.Project.build_path()] ++
    case System.get_env("JIDOKA_UI_LOCAL_PATH") do
      path when is_binary(path) and path != "" -> [Path.dirname(Path.expand(path))]
      _ -> []
    end

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  jidoka: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => asset_node_paths}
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
    env: %{"NODE_PATH" => asset_node_paths}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix and redact secret-bearing parameters.
config :phoenix,
  json_library: Jason,
  filter_parameters: ["password", "token", "secret", "api_key", "code", "state"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"

defmodule Jidoka.MixProject do
  use Mix.Project

  @version "1.0.0"
  @source_url "https://github.com/agentjido/jidoka"
  @description "Agent authoring, runtime, and chat for Phoenix applications."

  def project do
    [
      app: :jidoka,
      version: @version,
      name: "Jidoka",
      source_url: @source_url,
      homepage_url: "https://jido.run",
      description: @description,
      package: package(),
      docs: docs(),
      test_coverage: [tool: ExCoveralls],
      test_load_filters: [&test_file?/1],
      test_ignore_filters: [~r{^test/load/}],
      dialyzer: [plt_add_apps: [:mix]],
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      releases: releases(),
      aliases: aliases(),
      deps: deps(),
      compilers: [:boundary, :phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader]
    ]
  end

  defp package do
    [
      files: ~w(lib priv/gettext priv/repo priv/skills priv/static mix.exs README.md
           LICENSE CHANGELOG.md usage-rules.md docs/operations/embedded.md
           docs/operations/authentication.md docs/architecture/agent-chat-context.md),
      licenses: ["Apache-2.0"],
      links: %{
        "Changelog" => "https://hexdocs.pm/jidoka/changelog.html",
        "Discord" => "https://jido.run/discord",
        "Documentation" => "https://hexdocs.pm/jidoka",
        "GitHub" => @source_url,
        "Website" => "https://jido.run"
      }
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      filter_modules: fn module, _metadata ->
        module not in [
          Jidoka.Accounts,
          Jidoka.Accounts.Scope,
          Jidoka.Accounts.Store,
          Jidoka.Inference.Credentials.Store,
          Jidoka.Settings.Store
        ]
      end,
      skip_code_autolink_to: fn reference ->
        reference in ~w(Jidoka.Agents.Catalog.search/2 Jidoka.Storage.ObjectStore Jidoka.Storage.S3) or
          String.starts_with?(reference, "c:Jido.Agent.Extension.")
      end,
      extras: [
        "README.md",
        "CHANGELOG.md",
        "CONTRIBUTING.md",
        "usage-rules.md",
        "docs/operations/embedded.md",
        "docs/operations/authentication.md",
        "docs/operations/storage.md",
        "docs/architecture/agent-chat-context.md",
        "docs/architecture/capabilities.md",
        {"rel/app/README.md", [filename: "desktop-packaging", title: "Desktop Packaging"]}
      ]
    ]
  end

  # The Ash data layer and release dependency set are build-time choices.
  # Mix uses :host when MIX_TARGET is not set. Development uses PostgreSQL
  # and tests use SQLite unless a target is specified.
  defp build_target do
    case {Mix.env(), Mix.target()} do
      {:dev, :host} -> :server
      {:test, :host} -> :desktop
      {_env, target} -> target
    end
  end

  defp releases do
    case build_target() do
      :server -> [jidoka_server: [applications: [jidoka: :permanent]]]
      :desktop -> [jidoka_desktop: [applications: [jidoka: :permanent]]]
      _target -> []
    end
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Jidoka.Application, []},
      extra_applications: [:logger, :runtime_tools],
      env: [
        {Jidoka.Storage.ObjectStore,
         [
           backend: Jidoka.Storage.ObjectStore.Backend.VFS,
           backend_opts: [filesystem: :objects],
           key_prefix: "objects/sha256"
         ]},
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
        link_middleware: [JidokaLink.Middleware.Logging],
        link_clients: [],
        operator_link: JidokaLink
      ]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test, coveralls: :test, "coveralls.html": :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp test_file?(file) do
    String.ends_with?(file, "_test.exs") and
      (System.get_env("JIDOKA_LOAD") == "1" or
         not String.starts_with?(Path.relative_to_cwd(file), "test/load/"))
  end

  defp test(args) do
    unless "--no-start" in args do
      Mix.Task.run("ecto.create", ["--quiet"])
      Mix.Task.run("ecto.migrate", ["--quiet"])
    end

    Mix.Task.run("test", args)
  end

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    # Standalone releases build assets on an explicit target. The Hex package
    # built on :host ships the compiled output instead of the build dependencies.
    asset_envs = if Mix.target() == :host, do: [:dev, :test], else: [:dev, :test, :prod]

    [
      # Jido packages
      jido_dependency(),
      {:jido_vfs,
       github: "agentjido/jido_vfs",
       ref: "d8e473ca68c6e230f9aac2e63b9da47cc5382c0d",
       override: true},
      {:jido_workspace,
       github: "agentjido/jido_workspace",
       ref: "93ad3c84a3bec7bbfcc6807132c3aecc851eed5c",
       override: true},
      {:jido_shell,
       github: "agentjido/jido_shell",
       ref: "d2666d11cd082345b7c2b11328cfc5f6c89c88d5",
       override: true},
      {:jido_chat,
       github: "agentjido/jido_chat",
       ref: "8c090dda9db552a01446de6705c7c92a29dc8492",
       override: true},
      {:jido_browser,
       github: "agentjido/jido_browser",
       ref: "44737d26440b9ab1a2e12690aa15e60ca7bd1103",
       override: true},
      {:jido_connect,
       github: "agentjido/jido_connect",
       ref: "c8e12b724a8f6c045715a633fe3c7d01404720d9",
       override: true,
       sparse: "apps/jido_connect"},
      {:jido_harness,
       github: "agentjido/jido_harness",
       ref: "20fe00f7e954b8634b5ca73fc8cb7ee55230de24",
       override: true},
      {:jido_realm,
       github: "agentjido/jido_realm", ref: "6240931034ee4f68b72bd27f2007d14989e6aeb7"},
      {:jido_ui, github: "agentjido/jido_ui", ref: "6cce8e7f6c852e03366a8c7cd39dcdd346e3126b"},
      jidoka_ui_dependency(),
      {:jido_studio,
       github: "agentjido/jido_studio",
       ref: "31d3f5a57e80a204d5561987ac8643aaec033a3a",
       only: [:dev, :test]},
      {:jido_memory,
       github: "agentjido/jido_memory", ref: "83927cdd0f34b3569843e99848fa40b20dab498b"},
      {:arbor_mcp, "== 2.0.0-rc.7"},
      {:arbor_acp, "== 1.0.0-rc.5"},
      {:websockex, "~> 0.5"},
      {:websock_adapter, "~> 0.6"},
      # Arbor MCP still requires JSV 0.25. JSV 0.28 supports the patched IDNA 8 release.
      {:jsv, "~> 0.28.0", override: true},
      {:req_llm, "~> 1.30"},
      {:zoi, "~> 0.19.0", override: true},

      # Phoenix and database
      {:phoenix, "~> 1.8.17"},
      {:phoenix_ecto, "~> 4.5"},
      {:ash, "~> 3.39.1"},
      {:ash_authentication, "~> 5.0.0-rc.19"},
      {:ash_authentication_phoenix, "~> 3.0.0-rc.12"},
      {:ash_cloak, "~> 0.4.0"},
      {:ash_jido,
       github: "agentjido/ash_jido",
       ref: "ae6ebdfadad0676ce5047a6b8aa580cd66ad7012",
       override: true},
      {:ash_postgres, "~> 2.15"},
      {:ash_sqlite, "~> 0.2.19"},
      {:ecto_sediment, "== 0.1.0-beta.4", runtime: desktop_target?()},
      {:duckdbex, "== 0.7.1", targets: [:host, :desktop], runtime: desktop_target?()},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:bandit, "~> 1.14"},
      {:bcrypt_elixir, "~> 3.0"},
      {:boundary, "~> 0.12", runtime: false},
      {:picosat_elixir, "~> 0.2"},
      {:sourceror, "~> 1.7", only: [:dev, :test]},

      # HTML and LiveView
      {:phoenix_html, "~> 4.4"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.14"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      # Jido Chat still requires MDEx 0.14, which has security advisories.
      {:mdex, "~> 0.15.0", override: true},
      {:lumis, "~> 0.10.1"},
      {:lumis_wasm_json, "~> 0.26.4"},
      {:lumis_wasm_elixir, "~> 0.26.6"},

      # Assets
      {:esbuild, "~> 0.10", only: asset_envs, runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", only: asset_envs, runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       only: asset_envs,
       app: false,
       compile: false,
       depth: 1},

      # Application services
      {:swoosh, "~> 1.30"},
      {:req, "~> 0.5"},
      {:ex_aws, "~> 2.8"},
      {:ex_aws_s3, "~> 2.6"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},

      # Runtime and telemetry
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:dns_cluster, "~> 0.2.0"},
      {:mimic, "~> 2.0", only: :test},

      # Contributor and release tools
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: :dev, runtime: false},
      {:doctor, "~> 0.21", only: :dev, runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:excoveralls, "~> 0.18", only: :test, runtime: false},
      {:git_hooks, "~> 0.8", only: :dev, runtime: false},
      {:git_ops, "~> 2.12", only: :dev, runtime: false}
    ]
  end

  defp jido_dependency do
    case {Mix.env(), System.get_env("JIDO_LOCAL_PATH")} do
      {env, path} when env in [:dev, :test] and is_binary(path) and path != "" ->
        {:jido, path: path, override: true}

      _ ->
        {:jido,
         github: "agentjido/jido", ref: "169a07b830c03d352a3040359df4faf495aa1916", override: true}
    end
  end

  defp jidoka_ui_dependency do
    case {Mix.env(), System.get_env("JIDOKA_UI_LOCAL_PATH")} do
      {env, path} when env in [:dev, :test] and is_binary(path) and path != "" ->
        {:jidoka_ui, path: path, override: true}

      _ ->
        {:jidoka_ui,
         github: "agentjido/jidoka_ui", ref: "b891d5300d0c83d080687d72f96ada8407b0f359"}
    end
  end

  defp desktop_target?, do: build_target() == :desktop

  defp aliases do
    seeds =
      if Mix.env() == :dev and build_target() == :server do
        ["run priv/repo/seeds.exs"]
      else
        []
      end

    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate"] ++ seeds,
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      "phx.server": ["ecto.migrate --quiet", "phx.server"],
      test: [&test/1],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind jidoka", "esbuild jidoka"],
      "assets.deploy": [
        "tailwind jidoka --minify",
        "esbuild jidoka --minify",
        "phx.digest"
      ],
      install_hooks: ["git_hooks.install"],
      q: ["quality"],
      quality: [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "credo --min-priority high",
        "dialyzer",
        "doctor --raise"
      ],
      precommit: [
        "compile --warnings-as-errors",
        "deps.unlock --check-unused",
        "format --check-formatted",
        "test"
      ]
    ]
  end
end

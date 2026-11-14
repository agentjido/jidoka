defmodule Jidoka.MixProject do
  use Mix.Project

  def project do
    [
      app: :jidoka,
      version: "0.1.0",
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

  # The Ash data layer and release dependency set are build-time choices.
  # Mix uses :host when MIX_TARGET is not set. Local development defaults to
  # the Desktop target so a new checkout does not need PostgreSQL.
  defp build_target do
    case {Mix.env(), Mix.target()} do
      {env, :host} when env in [:dev, :test] -> :desktop
      {_env, target} -> target
    end
  end

  defp releases do
    case build_target() do
      :server -> [jidoka_server: [applications: [jidoka: :permanent]]]
      :desktop -> [jidoka_desktop: [applications: [jidoka: :permanent]]]
      :host -> []
      target -> Mix.raise("unsupported MIX_TARGET=#{inspect(target)}; expected desktop or server")
    end
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Jidoka.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test, "jido_v3.recovery": :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      # Jido packages
      {:jido, path: "../jido_core/jido", override: true},
      {:jido_vfs,
       github: "agentjido/jido_vfs",
       ref: "eba18f591b66a88efab4aacfd7cd50ab2475efee",
       override: true},
      {:jido_workspace,
       github: "agentjido/jido_workspace",
       ref: "93ad3c84a3bec7bbfcc6807132c3aecc851eed5c",
       override: true},
      {:jido_shell,
       github: "agentjido/jido_shell",
       ref: "f2addc04ca620078f74885cb71f10a7cd29f763e",
       override: true},
      {:jido_chat,
       github: "agentjido/jido_chat",
       ref: "5c211eb5c4b4152ec43b558c02226f57a2de61f9",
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
      {:arbor_mcp, "== 2.0.0-rc.7"},
      {:jsv, "~> 0.26.2", override: true},
      {:req_llm, "~> 1.30"},
      {:zoi, "~> 0.19.0", override: true},

      # Phoenix and database
      {:phoenix, "~> 1.8.15"},
      {:phoenix_ecto, "~> 4.5"},
      {:ash, "~> 3.37"},
      {:ash_authentication, "~> 4.15.0"},
      {:ash_authentication_phoenix, "~> 2.17.4"},
      {:ash_cloak, "~> 0.4.0"},
      {:ash_jido,
       github: "agentjido/ash_jido",
       ref: "ae6ebdfadad0676ce5047a6b8aa580cd66ad7012",
       override: true},
      {:ash_postgres, "~> 2.15"},
      {:ash_sqlite, "~> 0.2.19"},
      {:ecto_sediment, "== 0.1.0-beta.4", runtime: desktop_target?()},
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
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:mdex, "~> 0.14.2"},
      {:lumis, "~> 0.10.1"},
      {:lumis_wasm_json, "~> 0.26.4"},
      {:lumis_wasm_elixir, "~> 0.26.6"},

      # Assets
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:daisyui,
       github: "saadeghi/daisyui",
       tag: "v5.5.20",
       sparse: "packages/bundle",
       app: false,
       compile: false,
       depth: 1},

      # Application services
      {:swoosh, "~> 1.16"},
      {:req, "~> 0.5"},
      {:ex_aws, "~> 2.7"},
      {:ex_aws_s3, "~> 2.5"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},

      # Runtime and telemetry
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:dns_cluster, "~> 0.2.0"},
      {:mimic, "~> 2.0", only: :test}
    ]
  end

  defp desktop_target?, do: build_target() == :desktop

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      "phx.server": ["ecto.migrate --quiet", "phx.server"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind jidoka", "esbuild jidoka"],
      "assets.deploy": [
        "tailwind jidoka --minify",
        "esbuild jidoka --minify",
        "phx.digest"
      ],
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"],
      "jido_v3.recovery": [
        "test --seed 0 --max-cases 1 test/jidoka/agents_test.exs test/jidoka/runtime_lifecycle_test.exs test/jidoka/agents/operations_test.exs test/jidoka/ingress/delivery_coordinator_test.exs test/jidoka/sessions/recovery_test.exs test/jidoka/runs_test.exs test/jidoka/agents/schedules_test.exs test/jidoka/agents/deletion_test.exs"
      ]
    ]
  end
end

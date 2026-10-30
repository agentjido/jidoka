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
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:dev), do: ["lib", "dev"]
  defp elixirc_paths(:test), do: ["lib", "dev", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      # Jido packages
      {:jido, path: "../jido", override: true},
      {:jido_ai, github: "agentjido/jido_ai", branch: "release/v3"},
      beamloom_dep(:jido_vfs, "ae702fca9d78b81d9c8e7cf7ee624e8c819362c9"),
      beamloom_dep(:jido_workspace, "740ec401e4a4c68c5d4297f647a5d097def21478"),
      # Integrations
      {:jido_chat, path: "../../proj_jido_chat/jido_chat", override: true},
      # {:jido_browser, path: "../jido_browser"},
      # {:jido_cluster, path: "../jido_cluster"},
      {:jido_connect,
       github: "agentjido/jido_connect", branch: "release/3.0", sparse: "apps/jido_connect"},
      {:jido_harness, github: "agentjido/jido_harness", branch: "main"},
      {:arbor_mcp, "== 2.0.0-rc.6"},
      # {:dasp_ex, path: "../dasp/clients/elixir"},

      # Shared source overrides for the Jido packages
      {:jido_action, github: "agentjido/jido_action", branch: "release/v3", override: true},
      {:jido_signal, path: "../jido_signal", override: true},
      {:runic, github: "zblanco/runic", branch: "main", override: true},
      {:zoi,
       git: "https://github.com/mikehostetler/zoi.git",
       ref: "2fff2a23e23e7ac0b26f62f49bbc1b12f7818ac9",
       override: true},

      # Phoenix and database
      {:phoenix, "~> 1.8.15"},
      {:phoenix_ecto, "~> 4.5"},
      {:ash, "~> 3.37"},
      {:ash_authentication, "~> 4.15.0"},
      {:ash_authentication_phoenix, "~> 2.17.4"},
      {:ash_cloak, "~> 0.4.0"},
      {:ash_jido, "~> 3.0.0-beta.1"},
      {:ash_postgres, "~> 2.15"},
      {:ash_sqlite, "~> 0.2.19"},
      {:ecto_sediment, "== 0.1.0-beta.4", runtime: desktop_target?()},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:bandit, "~> 1.14"},
      {:bcrypt_elixir, "~> 3.0"},
      {:boundary, "~> 0.12", runtime: false},
      {:picosat_elixir, "~> 0.2"},

      # HTML and LiveView
      {:phoenix_html, "~> 4.1"},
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

  defp beamloom_dep(name, ref) do
    env_name = String.upcase(Atom.to_string(name)) <> "_PATH"
    local_path = System.get_env(env_name) || Path.expand("../../../BeamLoom/#{name}", __DIR__)

    if File.regular?(Path.join(local_path, "mix.exs")) do
      {name, path: local_path, override: true}
    else
      {name, github: "agentjido/#{name}", ref: ref, override: true}
    end
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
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
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"]
    ]
  end
end

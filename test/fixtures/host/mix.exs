defmodule Pickle.MixProject do
  use Mix.Project

  def project do
    [
      app: :pickle,
      version: "0.1.0",
      deps_path: "../../../deps",
      lockfile: "../../../mix.lock",
      build_path: "../../../_build/embedded",
      deps: [{:jidoka, path: "../../.."}],
      aliases: [
        "ecto.setup": ["ecto.create", "ecto.migrate"],
        test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
      ]
    ]
  end

  def application, do: [mod: {Pickle.Application, []}]
end

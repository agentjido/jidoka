[
  import_deps: [:ash, :ash_postgres, :ash_sqlite, :ecto, :ecto_sql, :jido, :jido_ai, :phoenix],
  subdirectories: ["priv/repo/*/migrations"],
  plugins: [Phoenix.LiveView.HTMLFormatter],
  inputs: ["*.{heex,ex,exs}", "{config,lib,test}/**/*.{heex,ex,exs}", "priv/*/seeds.exs"]
]

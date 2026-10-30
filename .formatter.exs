[
  import_deps: [
    :ash,
    :ash_authentication,
    :ash_authentication_phoenix,
    :ash_cloak,
    :ash_postgres,
    :ash_sqlite,
    :ecto,
    :ecto_sql,
    :jido,
    :jido_action,
    :jido_ai,
    :phoenix
  ],
  locals_without_parens: [
    admin: 1,
    history_limit: 1,
    initial: 1,
    member_limit: 1,
    transition: 2
  ],
  subdirectories: ["priv/repo/*/migrations"],
  plugins: [Spark.Formatter, Phoenix.LiveView.HTMLFormatter],
  inputs: ["*.{heex,ex,exs}", "{config,lib,test}/**/*.{heex,ex,exs}", "priv/*/seeds.exs"]
]

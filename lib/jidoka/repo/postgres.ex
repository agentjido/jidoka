defmodule Jidoka.Repo.Postgres do
  @moduledoc "The PostgreSQL Repo used by the Server artifact."

  use AshPostgres.Repo, otp_app: :jidoka, warn_on_missing_ash_functions?: false

  @doc false
  def configured_repo, do: Application.get_env(:jidoka, :repo, __MODULE__)

  @doc false
  def ash_repo(_resource, _operation), do: configured_repo()

  @impl true
  def min_pg_version, do: %Version{major: 13, minor: 0, patch: 0}

  @impl true
  def installed_extensions, do: ["citext"]

  @impl true
  def migrations_path, do: "priv/repo/postgres/migrations"
end

defmodule Pickle.Repo do
  use AshPostgres.Repo, otp_app: :pickle, warn_on_missing_ash_functions?: false

  @impl true
  def min_pg_version, do: %Version{major: 13, minor: 0, patch: 0}

  @impl true
  def installed_extensions, do: ["citext"]
end

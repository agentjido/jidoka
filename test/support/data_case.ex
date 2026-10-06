defmodule Jidoka.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use Jidoka.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    repo = Jidoka.Data.repo()

    quote do
      alias unquote(repo), as: Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Jidoka.DataCase
    end
  end

  setup tags do
    Jidoka.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    repo = Jidoka.Data.repo()

    for application <- [:ash, :ecto_sql, adapter_application(), :jido] do
      {:ok, _started} = Application.ensure_all_started(application)
    end

    unless Process.whereis(repo), do: ExUnit.Callbacks.start_supervised!(repo)
    unless Process.whereis(Jidoka.Jido), do: ExUnit.Callbacks.start_supervised!(Jidoka.Jido)

    case Application.fetch_env!(:jidoka, :storage).target do
      :server ->
        pid = Ecto.Adapters.SQL.Sandbox.start_owner!(repo, shared: not tags[:async])
        on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

      :desktop ->
        reset_sqlite!(repo)
        on_exit(fn -> if Process.whereis(repo), do: reset_sqlite!(repo) end)
    end
  end

  defp adapter_application do
    Map.fetch!(%{server: :postgrex, desktop: :ecto_sqlite3}, Jidoka.Data.target())
  end

  defp reset_sqlite!(repo) do
    for table <- ["jidoka_agent_events", "jidoka_agents", "jido_persistence_records"] do
      Ecto.Adapters.SQL.query!(repo, "DELETE FROM #{table}", [])
    end

    :ok
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end

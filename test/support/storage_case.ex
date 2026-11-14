defmodule Jidoka.StorageCase do
  use Boundary, top_level?: true, check: [in: false, out: false]

  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  PostgreSQL tests use the SQL sandbox. Desktop tests use one isolated,
  unencrypted Turso database and reset its tables between synchronous tests.
  """

  use ExUnit.CaseTemplate

  using do
    repo = Jidoka.Storage.repo()

    quote do
      alias unquote(repo), as: Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Jidoka.StorageCase
    end
  end

  setup tags do
    Jidoka.StorageCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    repo = Jidoka.Storage.repo()

    target = :jidoka |> Application.fetch_env!(:storage) |> Map.fetch!(:target)

    if target == :desktop and tags[:async] do
      raise "Desktop database tests must use async: false"
    end

    for application <- [:ash, :ecto_sql, adapter_application(), :jido] do
      {:ok, _started} = Application.ensure_all_started(application)
    end

    unless Process.whereis(repo), do: ExUnit.Callbacks.start_supervised!(repo)
    unless Process.whereis(Jidoka.Jido), do: ExUnit.Callbacks.start_supervised!(Jidoka.Jido)

    unless Process.whereis(Jidoka.Onboarding.GuideSession),
      do: ExUnit.Callbacks.start_supervised!(Jidoka.Onboarding.GuideSession)

    case Application.fetch_env!(:jidoka, :storage).target do
      :server ->
        pid = Ecto.Adapters.SQL.Sandbox.start_owner!(repo, shared: not tags[:async])
        on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

      :desktop ->
        reset_sqlite!(repo)
        on_exit(fn -> if Process.whereis(repo), do: reset_sqlite!(repo) end)
    end

    if not tags[:async] do
      {:ok, _guide} = Jidoka.Onboarding.reset_guide()
    end

    :ok
  end

  defp adapter_application do
    Map.fetch!(%{server: :postgrex, desktop: :sediment}, Jidoka.Storage.target())
  end

  defp reset_sqlite!(repo) do
    for table <- [
          "jidoka_auth_tokens",
          "jidoka_users",
          "jidoka_settings",
          "jidoka_agent_deletions",
          "jidoka_agent_operations",
          "jidoka_run_approvals",
          "jidoka_background_runs",
          "jidoka_agent_schedules",
          "jidoka_ingress_lifecycle_entries",
          "jidoka_ingress_credentials",
          "jidoka_ingress_items",
          "jidoka_ingress_inboxes",
          "jidoka_chat_agent_bindings",
          "jidoka_chat_messages",
          "jidoka_chat_rooms",
          "jidoka_messages",
          "jidoka_session_requests",
          "jidoka_sessions",
          "jidoka_storage_credentials",
          "jidoka_provider_credentials",
          "jidoka_agent_events",
          "jidoka_agent_provisioning",
          "jidoka_agents",
          "jido_persistence_records"
        ] do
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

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

    case Application.fetch_env!(:jidoka, :storage).target do
      :server ->
        pid = Ecto.Adapters.SQL.Sandbox.start_owner!(repo, shared: not tags[:async])
        on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

      :desktop ->
        reset_sqlite!(repo)
        on_exit(fn -> if Process.whereis(repo), do: reset_sqlite!(repo) end)
    end

    :ok
  end

  @doc "Starts the Agent runtime and the Chat reply worker for an integration test."
  def start_chat_runtime! do
    ExUnit.Callbacks.start_supervised!(Jidoka.Jido)
    ExUnit.Callbacks.start_supervised!(Jidoka.Runtime.chat_reply_child())
  end

  @doc "Creates the owner for a storage or protocol test."
  def create_test_owner! do
    {:ok, owner} = Jidoka.Accounts.claim_local_owner("Owner", "owner@jidoka.test")
    owner
  end

  defp adapter_application do
    Map.fetch!(%{server: :postgrex, desktop: :sediment}, Jidoka.Storage.target())
  end

  defp reset_sqlite!(repo) do
    for table <- [
          "jidoka_link_credentials",
          "jidoka_identity_bindings",
          "jidoka_auth_tokens",
          "jidoka_users",
          "jidoka_settings",
          "jidoka_chat_agent_bindings",
          "jidoka_chat_memberships",
          "jidoka_chat_room_settings",
          "jidoka_chat_summaries",
          "jidoka_chat_reply_work",
          "jidoka_chat_message_mentions",
          "jidoka_chat_messages",
          "jidoka_chat_rooms",
          "jidoka_storage_credentials",
          "jidoka_provider_credentials",
          "jidoka_inference_usage",
          "jidoka_agent_drafts",
          "jidoka_agent_revision",
          "jidoka_realms",
          "jido_persistence_records"
        ] do
      Ecto.Adapters.SQL.query!(repo, "DELETE FROM #{table}", [])
    end

    Ecto.Adapters.SQL.query!(
      repo,
      "DELETE FROM jidoka_realm_profiles WHERE id <> 'local-files'",
      []
    )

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

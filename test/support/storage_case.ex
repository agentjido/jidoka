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

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox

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
        pid = Sandbox.start_owner!(repo, shared: not tags[:async])
        on_exit(fn -> Sandbox.stop_owner(pid) end)

      :desktop ->
        reset_sqlite!(repo)
        on_exit(fn -> reset_running_repo(repo) end)
    end

    :ok
  end

  defp reset_running_repo(repo) do
    if Process.whereis(repo), do: reset_sqlite!(repo)
  end

  @doc "Waits for checkpoint cleanup before restarting the supervised Jido instance."
  def restart_jido!(opts \\ []) do
    # Stopping a task during a query disconnects the shared PostgreSQL sandbox.
    for pid <- Task.Supervisor.children(Jidoka.Jido.TaskSupervisor) do
      ref = Process.monitor(pid)

      receive do
        {:DOWN, ^ref, :process, ^pid, reason} when reason in [:normal, :noproc] -> :ok
        {:DOWN, ^ref, :process, ^pid, reason} -> raise "Jido task failed: #{inspect(reason)}"
      after
        5_000 -> raise "Jido task did not finish before restart"
      end
    end

    :ok = ExUnit.Callbacks.stop_supervised(Jidoka.Jido)
    ExUnit.Callbacks.start_supervised!({Jidoka.Jido, opts})
  end

  @doc "Starts the Agent runtime and the Chat reply worker for an integration test."
  def start_chat_runtime! do
    start_chat_agents!()
    start_chat_replies!()
  end

  @doc "Start the Agent runtime while accepted prompts remain queued."
  def start_chat_agents! do
    ExUnit.Callbacks.start_supervised!(Jido.Telemetry.AI)
    ExUnit.Callbacks.start_supervised!(Jidoka.Jido)
  end

  @doc "Start the reply worker after the test has subscribed to a queued Turn."
  def start_chat_replies! do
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
          "jidoka_inference_connections",
          "jidoka_provider_credentials",
          "jidoka_inference_usage",
          "jidoka_agent_drafts",
          "jidoka_runtime_work",
          "jidoka_agent_revision",
          "jidoka_realms",
          "jido_persistence_records"
        ] do
      SQL.query!(repo, "DELETE FROM #{table}", [])
    end

    SQL.query!(
      repo,
      "DELETE FROM jidoka_realm_profiles WHERE id <> 'local-files'",
      []
    )

    :ok
  end
end

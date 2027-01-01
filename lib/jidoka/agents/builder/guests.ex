defmodule Jidoka.Agents.Builder.Guests do
  @moduledoc """
  Keeps one Realm session for each workspace in which The Builder runs
  commands. A command runs in a container that the host selects, with the
  workspace files read-only.

  Set the runner and the named checks in the application environment:

      config :jidoka, :builder_guest,
        runner: {Jido.Realm.Runner.Docker, staged: [image: "my-toolchain:1"]},
        checks: %{"test" => %{command: "mix test"}},
        max_run_ms: 30_000

  Without this setting, `bash` and `run_check` are refused and The Builder
  works on files only.
  """

  use GenServer

  alias Jido.Realm.{Local, Placement, Profile, Session}
  alias Jidoka.Agents.Builder.GuestProfile

  # A session keeps a record of each run and accepts a limited number of
  # them. Replace it before that limit.
  @uses 1_000
  @runs 1_024

  def start_link(_opts), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  @doc "Returns the open session for the workspace at this folder."
  @spec session(String.t()) :: {:ok, pid(), Profile.t()} | {:error, term()}
  def session(root) when is_binary(root) do
    case Application.get_env(:jidoka, :builder_guest) do
      [_ | _] = config -> GenServer.call(__MODULE__, {:session, root, config}, 30_000)
      _unset -> {:error, :builder_runner_not_configured}
    end
  catch
    :exit, _reason -> {:error, :builder_runner_unavailable}
  end

  @impl true
  def init(sessions) do
    Process.flag(:trap_exit, true)
    {:ok, sessions}
  end

  @impl true
  def handle_call({:session, root, config}, _from, sessions) do
    case sessions do
      %{^root => {pid, profile, uses}} when uses < @uses ->
        {:reply, {:ok, pid, profile}, Map.put(sessions, root, {pid, profile, uses + 1})}

      _closed_or_used_up ->
        sessions = close(sessions, root)

        case open(root, config) do
          {:ok, pid, profile} = opened ->
            {:reply, opened, Map.put(sessions, root, {pid, profile, 1})}

          {:error, _reason} = error ->
            {:reply, error, sessions}
        end
    end
  end

  @impl true
  def handle_info({:EXIT, pid, _reason}, sessions) do
    {:noreply, Map.reject(sessions, fn {_root, {session, _profile, _uses}} -> session == pid end)}
  end

  def handle_info(_message, sessions), do: {:noreply, sessions}

  # Closing waits for a run in progress. The folder and its files stay.
  defp close(sessions, root) do
    case Map.pop(sessions, root) do
      {{pid, profile, _uses}, rest} ->
        _closed = Session.close(pid, profile)
        rest

      {nil, sessions} ->
        sessions
    end
  catch
    :exit, _reason -> Map.delete(sessions, root)
  end

  # The session borrows the folder, so closing it leaves the files in place.
  defp open(root, config) do
    options = [
      owner: self(),
      provider: {Placement, {:borrow, {Local, root}}},
      runners: %{bash: Keyword.fetch!(config, :runner)},
      coding: [bash: true, checks: Keyword.get(config, :checks, %{})],
      max_run_ms: Keyword.get(config, :max_run_ms, 30_000),
      max_requests: @runs
    ]

    with {:ok, profile} <- Profile.resolve(GuestProfile),
         {:ok, pid} <- Session.start_link(options) do
      case Session.open(pid, profile) do
        {:ok, _lease} ->
          {:ok, pid, profile}

        {:error, reason} ->
          Process.exit(pid, :shutdown)
          {:error, reason}
      end
    end
  rescue
    KeyError -> {:error, :builder_runner_not_configured}
  end
end

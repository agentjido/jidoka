defmodule Jidoka.System.UpgradeCheck do
  @moduledoc false

  use GenServer
  require Logger

  alias Jidoka.Settings
  alias Jidoka.System.ReleaseFeed

  @setting "updates.automatic_checks"
  @topic "system:upgrade"
  @task_supervisor Jidoka.System.UpgradeTasks
  @day 24 * 60 * 60
  @hour 60 * 60
  @maximum_timer 24 * @day
  @request_timeout 8_000

  def child(repository, version) do
    architecture = ReleaseFeed.architecture()

    if ReleaseFeed.valid_repository?(repository) and architecture do
      children = [
        {Task.Supervisor, name: @task_supervisor},
        {__MODULE__, repository: repository, version: version, architecture: architecture}
      ]

      Supervisor.child_spec({Supervisor, {children, [strategy: :one_for_all]}}, id: __MODULE__)
    end
  end

  def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  def status(version) do
    call(:status, %{
      configured?: false,
      automatic?: false,
      status: :unavailable,
      installed: version,
      last_checked_at: nil,
      update: nil,
      notification: nil
    })
  end

  def set_automatic(enabled) when is_boolean(enabled),
    do: call({:set_automatic, enabled}, {:error, :unavailable})

  def check, do: call(:check, {:error, :unavailable})
  def subscribe, do: Phoenix.PubSub.subscribe(Jidoka.PubSub, @topic)

  defp call(message, fallback) do
    GenServer.call(__MODULE__, message, 2_000)
  catch
    :exit, _reason -> fallback
  end

  @impl true
  def init(options) do
    version = Keyword.fetch!(options, :version)

    state = %{
      repository: Keyword.fetch!(options, :repository),
      architecture: Keyword.fetch!(options, :architecture),
      version: version,
      installed: Version.parse!(version),
      request_options: Keyword.get(options, :request_options, []),
      task_supervisor: Keyword.get(options, :task_supervisor, @task_supervisor),
      clock: Keyword.get(options, :clock, fn -> System.system_time(:second) end),
      automatic?: false,
      status: :unavailable,
      release: nil,
      etag: nil,
      eligible: nil,
      last_checked_at: nil,
      timer: nil,
      expiry: nil,
      request: nil,
      manual_after: nil,
      retry_after: nil
    }

    {:ok, state, {:continue, :load_preference}}
  end

  @impl true
  def handle_continue(:load_preference, state) do
    state =
      case Settings.get(@setting) do
        {:ok, false} -> %{state | status: :disabled}
        {:ok, true} -> enable(state)
        {:error, :setting_not_found} -> enable(state)
        _error -> %{state | status: :unavailable}
      end

    changed()
    {:noreply, state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply,
     %{
       configured?: true,
       automatic?: state.automatic?,
       installed: state.version,
       status: state.status,
       last_checked_at: state.last_checked_at,
       update: if(state.status == :available, do: state.eligible),
       notification: if(state.automatic?, do: state.eligible)
     }, state}
  end

  def handle_call({:set_automatic, enabled}, _from, state) do
    case Settings.put(@setting, enabled) do
      :ok ->
        state =
          case {enabled, state.automatic?} do
            {true, false} -> enable(state)
            {false, true} -> disable(state)
            {false, false} when is_nil(state.request) -> %{state | status: :disabled}
            _ -> state
          end

        changed()
        {:reply, :ok, state}

      {:error, _reason} ->
        {:reply, {:error, :settings_unavailable}, state}
    end
  end

  def handle_call(:check, _from, %{request: request} = state) when not is_nil(request) do
    {:reply, :ok, %{state | request: %{request | trigger: :manual}}}
  end

  def handle_call(:check, _from, state) do
    now = state.clock.()

    cond do
      state.retry_after && now < state.retry_after ->
        {:reply, {:error, :rate_limited}, state}

      state.manual_after && now < state.manual_after ->
        {:reply, {:error, :cooldown}, state}

      true ->
        {:reply, :ok, start_check(state, :manual)}
    end
  end

  @impl true
  def handle_info({:check, token}, %{timer: {_timer, token}, automatic?: true} = state) do
    state = %{state | timer: nil}
    now = state.clock.()

    state =
      if state.retry_after && now < state.retry_after,
        do: schedule(state, state.retry_after - now),
        else: start_check(state, :automatic)

    {:noreply, state}
  end

  def handle_info({:expire, token}, %{expiry: {_timer, token}} = state) do
    changed()
    status = if state.status == :available, do: :unavailable, else: state.status
    {:noreply, %{state | eligible: nil, expiry: nil, status: status}}
  end

  def handle_info({ref, result}, %{request: %{task: %{ref: ref}}} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, finish(state, result)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{request: %{task: %{ref: ref}}} = state) do
    {:noreply, finish(state, {:error, :request_failed})}
  end

  def handle_info({:request_timeout, ref}, %{request: %{task: %{ref: ref, pid: pid}}} = state) do
    Process.demonitor(ref, [:flush])
    Process.exit(pid, :kill)
    {:noreply, finish(state, {:error, :timeout})}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp enable(state) do
    state = %{state | automatic?: true}

    if state.request do
      state
    else
      delay = max(0, (state.retry_after || 0) - state.clock.())
      status = if delay == 0, do: :checking, else: :unavailable
      schedule(%{state | status: status}, delay)
    end
  end

  defp disable(state) do
    cancel(state.timer)
    cancel(state.expiry)

    state = %{
      state
      | automatic?: false,
        eligible: nil,
        release: nil,
        etag: nil,
        timer: nil,
        expiry: nil
    }

    case state.request do
      %{trigger: :automatic, task: task, timeout: timeout} ->
        Process.cancel_timer(timeout)
        Process.demonitor(task.ref, [:flush])
        Process.exit(task.pid, :kill)
        %{state | request: nil, status: :disabled}

      %{trigger: :manual} ->
        state

      nil ->
        %{state | status: :disabled}
    end
  end

  defp start_check(state, trigger) do
    cancel(state.timer)

    task =
      Task.Supervisor.async_nolink(state.task_supervisor, fn ->
        ReleaseFeed.fetch(state.repository, state.etag, state.clock.(), state.request_options)
      end)

    timeout = Process.send_after(self(), {:request_timeout, task.ref}, @request_timeout)
    changed()

    %{
      state
      | request: %{task: task, trigger: trigger, timeout: timeout},
        timer: nil,
        status: :checking
    }
  end

  defp finish(state, result) do
    Process.cancel_timer(state.request.timeout)
    now = state.clock.()
    manual_after = if state.request.trigger == :manual, do: now + 60, else: state.manual_after
    state = %{state | request: nil, last_checked_at: now, manual_after: manual_after}

    state =
      case result do
        {:ok, release, etag} ->
          validate(%{state | release: release, etag: etag}, now)

        :not_modified when not is_nil(state.release) ->
          validate(state, now)

        :missing ->
          Logger.debug("Jidoka upgrade release feed is unavailable")
          state = clear_eligible(%{state | release: nil, etag: nil, status: :unavailable})
          schedule(state, @day)

        {:rate_limited, deadline} ->
          retry_after = max(now + @hour, deadline)
          retry(%{state | retry_after: retry_after}, :rate_limited, retry_after - now)

        {:error, :invalid_response} ->
          state
          |> clear_eligible()
          |> Map.merge(%{release: nil, etag: nil})
          |> retry(:invalid_response, @hour)

        {:error, reason} ->
          retry(state, reason, @hour)

        :not_modified ->
          retry(state, :invalid_response, @hour)
      end

    changed()
    state
  end

  defp validate(state, now) do
    state = clear_eligible(%{state | retry_after: nil})

    state =
      case ReleaseFeed.eligible(
             state.release,
             state.installed,
             state.repository,
             state.architecture,
             now
           ) do
        {:available, candidate} ->
          %{
            state
            | eligible: candidate,
              expiry: timer(:expire, 2 * @day),
              status: :available
          }

        status ->
          %{state | status: status}
      end

    schedule(state, @day)
  end

  defp retry(state, reason, interval) do
    Logger.debug("Jidoka upgrade check failed: #{reason}")
    schedule(%{state | status: :unavailable}, interval)
  end

  defp clear_eligible(state) do
    cancel(state.expiry)
    %{state | eligible: nil, expiry: nil}
  end

  defp schedule(%{automatic?: false} = state, _seconds), do: state

  defp schedule(state, seconds) do
    cancel(state.timer)
    %{state | timer: timer(:check, min(seconds, @maximum_timer))}
  end

  defp timer(message, seconds) do
    token = make_ref()
    {Process.send_after(self(), {message, token}, seconds * 1_000), token}
  end

  defp cancel(nil), do: :ok
  defp cancel({timer, _token}), do: Process.cancel_timer(timer)

  defp changed, do: Phoenix.PubSub.local_broadcast(Jidoka.PubSub, @topic, :upgrade_status_changed)
end

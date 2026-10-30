defmodule Jidoka.Onboarding.GuideAgent do
  @moduledoc """
  Deterministic Jido Agent for the first-run conversation.

  The FSM Plugin owns the current guide scene. The other fields describe
  transient UI activity. The Agent rebuilds all guide state from the trusted
  onboarding snapshot when a LiveView starts or reconnects.
  """

  alias Jidoka.Onboarding.Snapshot

  @activities [:idle, :scanning, :finishing]
  @errors [
    :state_unavailable,
    :scan_failed,
    :connection_timeout,
    :connection_rate_limited,
    :connection_incompatible,
    :connection_unavailable
  ]

  @signal_prefix "jidoka.onboarding.guide."
  @signals %{
    scan_started: @signal_prefix <> "scan.started",
    scan_owner_required: @signal_prefix <> "scan.owner_required",
    scan_connection_required: @signal_prefix <> "scan.connection_required",
    scan_provisioning: @signal_prefix <> "scan.provisioning",
    scan_completed: @signal_prefix <> "scan.completed",
    scan_failed: @signal_prefix <> "scan.failed",
    connection_reset: @signal_prefix <> "connection.reset",
    finish_started: @signal_prefix <> "finish.started",
    finish_failed: @signal_prefix <> "finish.failed",
    completed: @signal_prefix <> "completed"
  }

  @type scene ::
          :idle
          | :scanning
          | :owner_registration
          | :connection_setup
          | :model_verification
          | :ready
  @type activity :: :idle | :scanning | :finishing
  @type guide_error ::
          :state_unavailable
          | :scan_failed
          | :connection_timeout
          | :connection_rate_limited
          | :connection_incompatible
          | :connection_unavailable
  @type event ::
          :connection_reset
          | :scan_started
          | :scan_succeeded
          | :scan_failed
          | :finish_started
          | :finish_failed
          | :completed

  defmodule BeginScan do
    @moduledoc false

    use Jido.Action,
      name: "jidoka_onboarding_guide_begin_scan",
      description: "Marks the first-run system scan as active."

    @impl true
    def run(_params, %{agent_state: state}) do
      {:ok, %{state | activity: :scanning, error: nil}}
    end
  end

  defmodule FinishWork do
    @moduledoc false

    use Jido.Action,
      name: "jidoka_onboarding_guide_finish_work",
      description: "Clears active first-run work and display errors."

    @impl true
    def run(_params, %{agent_state: state}) do
      {:ok, %{state | activity: :idle, error: nil}}
    end
  end

  defmodule FailScan do
    @moduledoc false

    use Jido.Action,
      name: "jidoka_onboarding_guide_fail_scan",
      description: "Records a recoverable first-run scan failure."

    @impl true
    def run(_params, %{agent_state: state}) do
      {:ok, %{state | activity: :idle, error: :scan_failed}}
    end
  end

  defmodule BeginFinish do
    @moduledoc false

    use Jido.Action,
      name: "jidoka_onboarding_guide_begin_finish",
      description: "Marks model verification as active."

    @impl true
    def run(_params, %{agent_state: state}) do
      {:ok, %{state | activity: :finishing, error: nil}}
    end
  end

  defmodule FailFinish do
    @moduledoc false

    use Jido.Action,
      name: "jidoka_onboarding_guide_fail_finish",
      description: "Records a recoverable model verification failure.",
      schema:
        Zoi.object(%{
          error:
            Zoi.enum([
              :state_unavailable,
              :scan_failed,
              :connection_timeout,
              :connection_rate_limited,
              :connection_incompatible,
              :connection_unavailable
            ])
        })

    @impl true
    def run(%{error: error}, %{agent_state: state}) do
      {:ok, %{state | activity: :idle, error: error}}
    end
  end

  use Jido.Agent,
    name: "jidoka_onboarding_guide",
    description: "Guides the owner through first-run setup.",
    id: "jidoka/onboarding/guide",
    vsn: 1,
    plugins: [{Jido.Agent.Plugin.FSM, %{definition_vsn: 1}}]

  state do
    schema(
      Zoi.object(%{
        activity: Zoi.enum(@activities) |> Zoi.default(:idle),
        error: Zoi.enum(@errors) |> Zoi.nullable() |> Zoi.default(nil)
      })
    )
  end

  state_machine do
    initial(:idle)
    terminal(:ready)

    transition(:start_scan, from: :idle, route: :start_scan, to: :scanning)
    transition(:retry_scan, from: :scanning, route: :retry_scan, to: :scanning)
    transition(:rescan, from: :connection_setup, route: :rescan, to: :scanning)

    transition(:refresh_owner_models,
      from: :owner_registration,
      route: :refresh_owner_models,
      to: :scanning
    )

    transition(:refresh_models,
      from: :model_verification,
      route: :refresh_models,
      to: :scanning
    )

    transition(:require_owner,
      from: :scanning,
      route: :require_owner,
      to: :owner_registration
    )

    transition(:require_connection,
      from: :scanning,
      route: :require_connection,
      to: :connection_setup
    )

    transition(:verify_model,
      from: :scanning,
      route: :verify_model,
      to: :model_verification
    )

    transition(:scan_complete, from: :scanning, route: :scan_complete, to: :ready)
    transition(:scan_failed, from: :scanning, route: :scan_failed, to: :scanning)

    transition(:reset_connection,
      from: :model_verification,
      route: :reset_connection,
      to: :connection_setup
    )

    transition(:begin_finish,
      from: :model_verification,
      route: :begin_finish,
      to: :model_verification
    )

    transition(:finish_failed,
      from: :model_verification,
      route: :finish_failed,
      to: :model_verification
    )

    transition(:complete, from: :model_verification, route: :complete, to: :ready)
  end

  routes do
    signal_source("/jidoka/onboarding/guide")

    route(@signals.scan_started, BeginScan, as: :start_scan)
    route(@signals.scan_started, BeginScan, as: :retry_scan)
    route(@signals.scan_started, BeginScan, as: :rescan)
    route(@signals.scan_started, BeginScan, as: :refresh_owner_models)
    route(@signals.scan_started, BeginScan, as: :refresh_models)
    route(@signals.scan_owner_required, FinishWork, as: :require_owner)
    route(@signals.scan_connection_required, FinishWork, as: :require_connection)
    route(@signals.scan_provisioning, FinishWork, as: :verify_model)
    route(@signals.scan_completed, FinishWork, as: :scan_complete)
    route(@signals.scan_failed, FailScan, as: :scan_failed)
    route(@signals.connection_reset, FinishWork, as: :reset_connection)
    route(@signals.finish_started, BeginFinish, as: :begin_finish)
    route(@signals.finish_failed, FailFinish, as: :finish_failed)
    route(@signals.completed, FinishWork, as: :complete)
  end

  @doc "Builds a transient Guide Agent from the trusted onboarding snapshot."
  @spec from_snapshot(Snapshot.t(), keyword()) ::
          {:ok, Jido.Agent.instance()} | {:error, term()}
  def from_snapshot(%Snapshot{} = snapshot, opts \\ []) do
    id = Keyword.get(opts, :id, "global-onboarding-guide")

    state = %{
      fsm: %{current: scene_for(snapshot)},
      activity: Keyword.get(opts, :activity, :idle),
      error: Keyword.get(opts, :error)
    }

    instantiate(id: id, state: state)
  end

  @doc "Applies one named machine event without a live AgentServer."
  @spec transition(Jido.Agent.instance(), event(), map()) ::
          {:ok, Jido.Agent.instance(), [struct()]} | {:error, term()}
  def transition(%Jido.Agent{} = agent, event, data \\ %{}) when is_map(data) do
    with {:ok, signal} <- signal(event, data) do
      cmd(agent, signal)
    end
  end

  @doc "Builds one input Signal for the Guide Agent."
  @spec signal(event(), map()) :: {:ok, Jido.Signal.t()} | {:error, term()}
  def signal(event, data \\ %{}) when is_map(data) do
    with {:ok, signal_type} <- signal_type(event, data) do
      Jido.Agent.input_signal(definition(), signal_type, data)
    end
  end

  defp signal_type(:scan_succeeded, %{phase: :owner_required}),
    do: {:ok, @signals.scan_owner_required}

  defp signal_type(:scan_succeeded, %{phase: :connection_required}),
    do: {:ok, @signals.scan_connection_required}

  defp signal_type(:scan_succeeded, %{phase: :provisioning}),
    do: {:ok, @signals.scan_provisioning}

  defp signal_type(:scan_succeeded, %{phase: :complete}),
    do: {:ok, @signals.scan_completed}

  defp signal_type(event, _data) do
    case Map.fetch(@signals, event) do
      {:ok, signal_type} -> {:ok, signal_type}
      :error -> {:error, :unknown_guide_event}
    end
  end

  defp scene_for(%Snapshot{started_at: nil}), do: :idle
  defp scene_for(%Snapshot{phase: :welcome}), do: :scanning
  defp scene_for(%Snapshot{phase: :owner_required}), do: :owner_registration
  defp scene_for(%Snapshot{phase: :connection_required}), do: :connection_setup
  defp scene_for(%Snapshot{phase: :provisioning}), do: :model_verification
  defp scene_for(%Snapshot{phase: :complete}), do: :ready
end

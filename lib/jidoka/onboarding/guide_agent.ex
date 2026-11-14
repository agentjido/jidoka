defmodule Jidoka.Onboarding.GuideAgent do
  @moduledoc """
  Owns the transient first-run workflow and its conversation state.

  The Agent state is the only authority for an active onboarding session. The
  completed flag is the only onboarding value that survives an application
  restart.
  """

  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.{GuideStep, Snapshot}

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
    scan_failed: @signal_prefix <> "scan.failed",
    connection_selected_owner_required: @signal_prefix <> "connection.selected.owner_required",
    connection_selected: @signal_prefix <> "connection.selected",
    owner_connection_required: @signal_prefix <> "owner.connection_required",
    owner_provisioning: @signal_prefix <> "owner.provisioning",
    connection_reset: @signal_prefix <> "connection.reset",
    finish_started: @signal_prefix <> "finish.started",
    finish_failed: @signal_prefix <> "finish.failed",
    connection_verified: @signal_prefix <> "connection.verified",
    handoff_completed: @signal_prefix <> "handoff.completed",
    completed: @signal_prefix <> "completed"
  }

  @type scene ::
          :idle
          | :scanning
          | :owner_registration
          | :connection_setup
          | :model_verification
          | :ready

  @type event ::
          :scan_started
          | :scan_succeeded
          | :scan_failed
          | :connection_selected
          | :owner_registered
          | :connection_reset
          | :finish_started
          | :finish_failed
          | :connection_verified
          | :handoff_completed
          | :completed

  use Jido.Agent,
    name: "jidoka_onboarding_guide",
    description: "Guides the owner through first-run setup.",
    id: "jidoka/onboarding/guide",
    vsn: 2,
    plugins: [{Jido.Agent.Plugin.FSM, %{definition_vsn: 2}}]

  state do
    schema Jido.Joi.object(%{
             activity: Jido.Joi.enum(@activities) |> Jido.Joi.default(:idle),
             error: Jido.Joi.enum(@errors) |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             agent_name:
               Jido.Joi.string()
               |> Jido.Joi.min(1)
               |> Jido.Joi.max(200)
               |> Jido.Joi.default("Jido"),
             started_at: Zoi.datetime() |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             scan_completed_at: Zoi.datetime() |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             connection:
               Jido.Joi.object(%{
                 source: Jido.Joi.enum([:environment, :stored, :local]),
                 provider: Jido.Joi.string() |> Jido.Joi.min(1),
                 model: Jido.Joi.string() |> Jido.Joi.min(1)
               })
               |> Jido.Joi.nullable()
               |> Jido.Joi.default(nil),
             connection_confirmed_at:
               Zoi.datetime() |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             connection_verified_at:
               Zoi.datetime() |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             owner_name: Jido.Joi.string() |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             owner_email: Jido.Joi.string() |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             owner_registered?: Jido.Joi.boolean() |> Jido.Joi.default(false),
             completed_at: Zoi.datetime() |> Jido.Joi.nullable() |> Jido.Joi.default(nil),
             conversation: Jido.Joi.list(Jido.Joi.map()) |> Jido.Joi.default([])
           })
  end

  state_machine do
    initial :idle

    transition :start_scan, from: :idle, route: :start_scan, to: :scanning
    transition :retry_scan, from: :scanning, route: :retry_scan, to: :scanning

    transition :rescan_for_owner,
      from: :owner_registration,
      route: :rescan_for_owner,
      to: :scanning

    transition :rescan_for_connection,
      from: :connection_setup,
      route: :rescan_for_connection,
      to: :scanning

    transition :rescan_for_model,
      from: :model_verification,
      route: :rescan_for_model,
      to: :scanning

    transition :require_owner, from: :scanning, route: :require_owner, to: :owner_registration

    transition :require_connection,
      from: :scanning,
      route: :require_connection,
      to: :connection_setup

    transition :verify_scanned_model,
      from: :scanning,
      route: :verify_scanned_model,
      to: :model_verification

    transition :scan_failed, from: :scanning, route: :scan_failed, to: :scanning

    transition :select_before_owner,
      from: :owner_registration,
      route: :select_before_owner,
      to: :owner_registration

    transition :select_connection,
      from: :connection_setup,
      route: :select_connection,
      to: :model_verification

    transition :replace_connection,
      from: :model_verification,
      route: :replace_connection,
      to: :model_verification

    transition :owner_needs_connection,
      from: :owner_registration,
      route: :owner_needs_connection,
      to: :connection_setup

    transition :owner_has_connection,
      from: :owner_registration,
      route: :owner_has_connection,
      to: :model_verification

    transition :reset_connection,
      from: :model_verification,
      route: :reset_connection,
      to: :connection_setup

    transition :begin_finish,
      from: :model_verification,
      route: :begin_finish,
      to: :model_verification

    transition :finish_failed,
      from: :model_verification,
      route: :finish_failed,
      to: :model_verification

    transition :connection_verified,
      from: :model_verification,
      route: :connection_verified,
      to: :model_verification

    transition :handoff_completed,
      from: :model_verification,
      route: :handoff_completed,
      to: :ready

    transition :completed, from: :ready, route: :completed, to: :ready
  end

  routes do
    signal_source "/jidoka/onboarding/guide"

    route @signals.scan_started, GuideStep, as: :start_scan
    route @signals.scan_started, GuideStep, as: :retry_scan
    route @signals.scan_started, GuideStep, as: :rescan_for_owner
    route @signals.scan_started, GuideStep, as: :rescan_for_connection
    route @signals.scan_started, GuideStep, as: :rescan_for_model
    route @signals.scan_owner_required, GuideStep, as: :require_owner
    route @signals.scan_connection_required, GuideStep, as: :require_connection
    route @signals.scan_provisioning, GuideStep, as: :verify_scanned_model
    route @signals.scan_failed, GuideStep, as: :scan_failed
    route @signals.connection_selected_owner_required, GuideStep, as: :select_before_owner
    route @signals.connection_selected, GuideStep, as: :select_connection
    route @signals.connection_selected, GuideStep, as: :replace_connection
    route @signals.owner_connection_required, GuideStep, as: :owner_needs_connection
    route @signals.owner_provisioning, GuideStep, as: :owner_has_connection
    route @signals.connection_reset, GuideStep, as: :reset_connection
    route @signals.finish_started, GuideStep, as: :begin_finish
    route @signals.finish_failed, GuideStep, as: :finish_failed
    route @signals.connection_verified, GuideStep, as: :connection_verified
    route @signals.handoff_completed, GuideStep, as: :handoff_completed
    route @signals.completed, GuideStep, as: :completed
  end

  @doc "Builds a new transient Guide Agent."
  @spec new(keyword()) :: {:ok, Jido.Agent.instance()} | {:error, term()}
  def new(opts \\ []) do
    completed_at = Keyword.get(opts, :completed_at)
    scene = if completed_at, do: :ready, else: :idle

    state = %{
      fsm: %{current: scene},
      activity: :idle,
      error: Keyword.get(opts, :error),
      agent_name: Keyword.get(opts, :agent_name, "Jido"),
      started_at: Keyword.get(opts, :started_at),
      scan_completed_at: Keyword.get(opts, :scan_completed_at),
      connection: Keyword.get(opts, :connection),
      connection_confirmed_at: Keyword.get(opts, :connection_confirmed_at),
      connection_verified_at: Keyword.get(opts, :connection_verified_at),
      owner_name: Keyword.get(opts, :owner_name),
      owner_email: Keyword.get(opts, :owner_email),
      owner_registered?: Keyword.get(opts, :owner_registered?, false),
      completed_at: completed_at,
      conversation: Keyword.get(opts, :conversation, [])
    }

    instantiate(id: Keyword.get(opts, :id, "global-onboarding-guide"), state: state)
  end

  @doc "Applies one workflow event to the Guide Agent."
  @spec transition(Jido.Agent.instance(), event(), map()) ::
          {:ok, Jido.Agent.instance(), [struct()]} | {:error, term()}
  def transition(%Jido.Agent{} = agent, event, data \\ %{}) when is_map(data) do
    with :ok <- validate_event(agent, event, data),
         data <- enrich(agent, event, data),
         {:ok, signal} <- signal(agent, event, data) do
      cmd(agent, signal)
    end
  end

  @doc "Returns the public view of the active Guide Agent state."
  @spec snapshot(Jido.Agent.instance()) :: Snapshot.t()
  def snapshot(%Jido.Agent{state: state}) do
    %Snapshot{
      phase: phase(state),
      agent_name: state.agent_name,
      started_at: state.started_at,
      scan_completed_at: state.scan_completed_at,
      connection: state.connection,
      connection_confirmed_at: state.connection_confirmed_at,
      connection_verified_at: state.connection_verified_at,
      owner_name: state.owner_name,
      owner_email: state.owner_email,
      completed_at: state.completed_at,
      owner_registered?: state.owner_registered?
    }
  end

  @doc false
  @spec sync_owner(Jido.Agent.instance(), User.t() | nil) ::
          {:ok, Jido.Agent.instance()} | {:error, term()}
  def sync_owner(%Jido.Agent{} = agent, nil) do
    Jido.Agent.set(agent, owner_registered?: false, owner_name: nil, owner_email: nil)
  end

  def sync_owner(%Jido.Agent{} = agent, %User{} = owner) do
    Jido.Agent.set(agent,
      owner_registered?: true,
      owner_name: owner.name,
      owner_email: to_string(owner.email)
    )
  end

  defp signal(agent, :scan_succeeded, data) do
    signal_type =
      cond do
        not data.owner_registered? -> @signals.scan_owner_required
        is_nil(data.connection) -> @signals.scan_connection_required
        true -> @signals.scan_provisioning
      end

    Jido.Signal.new(signal_type, data, source: agent.signal_source)
  end

  defp signal(agent, :connection_selected, data) do
    signal_type =
      if data.owner_registered?,
        do: @signals.connection_selected,
        else: @signals.connection_selected_owner_required

    Jido.Signal.new(signal_type, data, source: agent.signal_source)
  end

  defp signal(agent, :owner_registered, data) do
    signal_type =
      if is_nil(data.connection),
        do: @signals.owner_connection_required,
        else: @signals.owner_provisioning

    Jido.Signal.new(signal_type, data, source: agent.signal_source)
  end

  defp signal(agent, event, data) do
    case Map.fetch(@signals, event) do
      {:ok, signal_type} ->
        Jido.Signal.new(signal_type, data, source: agent.signal_source)

      :error ->
        {:error, :unknown_guide_event}
    end
  end

  defp enrich(agent, event, data) do
    data
    |> Map.merge(event_defaults(event), fn _key, supplied, _default -> supplied end)
    |> Map.put(:conversation, append_conversation(agent.state.conversation, event))
  end

  defp event_defaults(:scan_started), do: %{activity: :scanning, error: nil}
  defp event_defaults(:scan_succeeded), do: %{activity: :idle, error: nil}
  defp event_defaults(:scan_failed), do: %{activity: :idle, error: :scan_failed}
  defp event_defaults(:connection_selected), do: %{activity: :idle, error: nil}
  defp event_defaults(:owner_registered), do: %{activity: :idle, error: nil}

  defp event_defaults(:connection_reset) do
    %{
      activity: :idle,
      error: nil,
      connection: nil,
      connection_confirmed_at: nil,
      connection_verified_at: nil
    }
  end

  defp event_defaults(:finish_started), do: %{activity: :finishing, error: nil}
  defp event_defaults(:finish_failed), do: %{activity: :idle}
  defp event_defaults(:connection_verified), do: %{activity: :finishing, error: nil}
  defp event_defaults(:handoff_completed), do: %{activity: :idle, error: nil}
  defp event_defaults(:completed), do: %{activity: :idle, error: nil}
  defp event_defaults(_event), do: %{}

  defp validate_event(
         %Jido.Agent{state: %{started_at: %DateTime{}, agent_name: current}},
         :scan_started,
         %{agent_name: requested}
       )
       when current != requested,
       do: {:error, :invalid_transition}

  defp validate_event(_agent, _event, _data), do: :ok

  defp append_conversation(conversation, event) do
    conversation ++ [%{"event" => Atom.to_string(event)}]
  end

  defp phase(%{completed_at: %DateTime{}}), do: :complete
  defp phase(%{fsm: %{current: scene}}) when scene in [:idle, :scanning], do: :welcome
  defp phase(%{fsm: %{current: :owner_registration}}), do: :owner_required
  defp phase(%{fsm: %{current: :connection_setup}}), do: :connection_required

  defp phase(%{fsm: %{current: scene}}) when scene in [:model_verification, :ready],
    do: :provisioning
end

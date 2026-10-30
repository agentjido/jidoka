defmodule Jidoka.Onboarding do
  use Boundary,
    deps: [Jidoka.{Accounts, Agents, Authentication, Capabilities, Chat, Inference, Settings}],
    exports: [Access, GuideAgent, ScanResult, Snapshot]

  @moduledoc "Coordinates side effects for the transient onboarding Guide Agent."

  alias Jidoka.{Accounts, Inference, Settings}
  alias Jidoka.Accounts.User

  alias Jidoka.Onboarding.{
    Access,
    AgentProvisioner,
    Connection,
    Conversation,
    GuideAgent,
    GuideSession,
    ScanResult,
    Snapshot
  }

  @completion_key "onboarding.completed"
  @verification_lock :connection_verification
  @authentication_profile Application.compile_env!(:jidoka, :authentication).profile

  @type error ::
          :invalid_agent_name
          | :invalid_connection
          | :invalid_owner_email
          | :invalid_owner_name
          | :invalid_transition
          | :owner_required
          | :accounts_storage_error
          | :settings_storage_error
          | :scan_failed
          | Inference.probe_error()

  @doc "Returns the active Guide Agent after it is aligned with durable product facts."
  @spec guide() :: {:ok, Jido.Agent.instance()} | {:error, error() | term()}
  def guide, do: sync_guide()

  @doc "Returns the current safe view of the transient Guide Agent."
  @spec snapshot() :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def snapshot do
    with {:ok, guide} <- sync_guide() do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  @doc "Initializes the transient guide session."
  @spec initialize() :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def initialize, do: snapshot()

  @doc "Returns the trusted global access decision for one product surface."
  @spec access(Access.surface(), User.t() | nil) :: Access.decision()
  def access(surface, user \\ nil) do
    with {:ok, completed?} <- completion_value(),
         {:ok, owner} <- Accounts.owner() do
      Access.decide(
        surface,
        completed?,
        not is_nil(owner),
        user,
        Jidoka.Authentication.profile()
      )
    else
      {:error, _reason} -> {:deny, :access_denied}
    end
  end

  @doc "Starts or retries the guide scan."
  @spec start(String.t() | nil) :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def start(agent_name \\ "Jido") do
    with {:ok, agent_name} <- normalize_agent_name(agent_name),
         {:ok, guide} <- sync_guide(),
         started_at = guide.state.started_at || DateTime.utc_now(),
         {:ok, guide} <-
           GuideSession.transition(:scan_started, %{
             agent_name: agent_name,
             started_at: started_at
           }) do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  @doc false
  @spec begin_scan() :: {:ok, Snapshot.t()} | {:error, term()}
  def begin_scan do
    with {:ok, guide} <- sync_guide(),
         {:ok, guide} <-
           GuideSession.transition(:scan_started, %{
             agent_name: guide.state.agent_name,
             started_at: guide.state.started_at || DateTime.utc_now()
           }) do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  @doc "Runs the transient system scan and gives its normalized result to the Guide Agent."
  @spec scan(keyword()) :: {:ok, ScanResult.t()} | {:error, error() | term()}
  def scan(opts \\ []) do
    raw_scan = Keyword.get_lazy(opts, :scan, &Inference.scan/0)
    assessment = Inference.assess(raw_scan, opts)

    with {:ok, snapshot} <- record_scan(assessment.recommendation) do
      {:ok,
       %ScanResult{
         snapshot: snapshot,
         findings: assessment.findings,
         models: assessment.models,
         recommendation: assessment.recommendation
       }}
    end
  rescue
    _exception -> fail_scan()
  catch
    _kind, _reason -> fail_scan()
  end

  @doc "Gives one normalized scan decision to the Guide Agent."
  @spec record_scan(map() | nil) :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def record_scan(connection) do
    with {:ok, connection} <- Connection.normalize(connection),
         {:ok, guide} <- sync_guide(),
         true <- match?(%DateTime{}, guide.state.started_at),
         {:ok, owner} <- Accounts.owner(),
         {:ok, guide} <-
           GuideSession.transition(
             :scan_succeeded,
             owner_data(owner, %{
               connection: connection,
               scan_completed_at: DateTime.utc_now()
             })
           ) do
      {:ok, GuideAgent.snapshot(guide)}
    else
      false -> {:error, :invalid_transition}
      {:error, _reason} = error -> error
    end
  end

  @doc "Reconciles an owner created by an authentication or local-device flow."
  @spec reconcile_owner() :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def reconcile_owner do
    with {:ok, guide} <- sync_guide(),
         {:ok, owner} <- Accounts.owner() do
      reconcile_owner(guide, owner)
    end
  end

  @doc "Selects and confirms one model connection in the Guide Agent."
  @spec choose_connection(map()) :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def choose_connection(connection), do: select_connection(connection)

  @doc "Selects and confirms one model connection in the Guide Agent."
  @spec select_connection(map()) :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def select_connection(connection) do
    with {:ok, connection} <- required_connection(connection),
         {:ok, _guide} <- sync_guide(),
         {:ok, owner} <- Accounts.owner(),
         :ok <- selection_allowed(owner),
         {:ok, guide} <-
           GuideSession.transition(
             :connection_selected,
             owner_data(owner, %{
               connection: connection,
               connection_confirmed_at: DateTime.utc_now(),
               connection_verified_at: nil
             })
           ) do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  @doc "Confirms the current model connection."
  @spec confirm_connection(map()) :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def confirm_connection(connection) do
    with {:ok, connection} <- required_connection(connection),
         {:ok, guide} <- sync_guide(),
         true <- Connection.matches?(guide.state, connection) do
      if guide.state.connection_confirmed_at do
        {:ok, GuideAgent.snapshot(guide)}
      else
        select_connection(connection)
      end
    else
      false -> {:error, :invalid_connection}
      {:error, _reason} = error -> error
    end
  end

  @doc "Claims the one local owner and gives that fact to the Guide Agent."
  @spec claim_local_owner(String.t(), String.t()) ::
          {:ok, %{owner: User.t(), snapshot: Snapshot.t()}} | {:error, error() | term()}
  def claim_local_owner(name, email) do
    with {:ok, name} <- normalize_owner_name(name),
         {:ok, email} <- normalize_owner_email(email),
         {:ok, guide} <- sync_guide(),
         {:ok, owner} <- Accounts.claim_local_owner(name, email),
         {:ok, guide} <-
           GuideSession.transition(
             :owner_registered,
             owner_data(owner, %{connection: guide.state.connection})
           ) do
      {:ok, %{owner: owner, snapshot: GuideAgent.snapshot(guide)}}
    end
  end

  @doc "Returns an unverified connection to provider selection."
  @spec reset_connection() :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def reset_connection do
    with {:ok, _owner} <- require_owner(),
         {:ok, guide} <- sync_guide(),
         false <- match?(%DateTime{}, guide.state.connection_verified_at),
         {:ok, guide} <- GuideSession.transition(:connection_reset) do
      {:ok, GuideAgent.snapshot(guide)}
    else
      true -> {:error, :invalid_transition}
      {:error, _reason} = error -> error
    end
  end

  @doc false
  @spec begin_finish() :: {:ok, Snapshot.t()} | {:error, term()}
  def begin_finish do
    with {:ok, _owner} <- require_owner(),
         {:ok, guide} <- sync_guide(),
         true <- match?(%DateTime{}, guide.state.connection_confirmed_at) do
      begin_finish(guide)
    else
      false -> {:error, :invalid_transition}
      {:error, _reason} = error -> error
    end
  end

  @doc false
  @spec fail_finish(atom()) :: {:ok, Snapshot.t()} | {:error, term()}
  def fail_finish(error) do
    with {:ok, guide} <- GuideSession.transition(:finish_failed, %{error: error}) do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  @doc "Verifies the selected compatible model with one bounded live probe."
  @spec verify_connection(keyword()) :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def verify_connection(opts \\ []) do
    :global.trans({{__MODULE__, @verification_lock}, self()}, fn ->
      verify_connection_locked(opts)
    end)
  end

  @doc "Provisions the permanent Jido Agent from the verified Guide Agent state."
  @spec provision_agent() :: {:ok, Jidoka.Agents.agent_view()} | {:error, error() | term()}
  def provision_agent do
    with {:ok, _owner} <- require_owner(),
         {:ok, guide} <- sync_guide(),
         true <- match?(%DateTime{}, guide.state.connection_verified_at) do
      AgentProvisioner.provision(guide.state.agent_name)
    else
      false -> {:error, :invalid_transition}
      {:error, _reason} = error -> error
    end
  end

  @doc "Starts the permanent onboarding chat after model verification."
  @spec start_agent_chat(keyword()) :: {:ok, map()} | {:error, error() | term()}
  def start_agent_chat(opts \\ []) do
    with {:ok, owner} <- require_owner(),
         {:ok, guide} <- sync_guide(),
         true <- match?(%DateTime{}, guide.state.connection_verified_at),
         {:ok, _agent} <- AgentProvisioner.provision(guide.state.agent_name),
         snapshot = GuideAgent.snapshot(guide),
         {:ok, chat} <- Conversation.handoff(owner, snapshot, opts),
         {:ok, _guide} <- complete_handoff(guide) do
      {:ok, chat}
    else
      false -> {:error, :invalid_transition}
      {:error, _reason} = error -> error
    end
  end

  @doc "Marks onboarding complete after the Guide Agent finishes the handoff."
  @spec complete() :: {:ok, Snapshot.t()} | {:error, error() | term()}
  def complete do
    with {:ok, completed?} <- completion_value() do
      if completed?, do: snapshot(), else: finish_completion()
    end
  end

  @doc "Returns true only when the global completion setting is true."
  @spec complete?() :: boolean()
  def complete?, do: completion_value() == {:ok, true}

  @doc false
  @spec reset_guide() :: {:ok, Jido.Agent.instance()} | {:error, term()}
  def reset_guide, do: GuideSession.reset()

  defp finish_completion do
    with {:ok, owner} <- require_owner(),
         {:ok, guide} <- sync_guide(),
         true <- guide.state.fsm.current == :ready,
         true <- match?(%DateTime{}, guide.state.connection_verified_at),
         {:ok, _agent} <- AgentProvisioner.provision(guide.state.agent_name),
         :ok <- Settings.put(@completion_key, true, updated_by: owner.id),
         {:ok, guide} <-
           GuideSession.transition(:completed, %{completed_at: DateTime.utc_now()}) do
      {:ok, GuideAgent.snapshot(guide)}
    else
      false -> {:error, :invalid_transition}
      {:error, _reason} = error -> error
    end
  end

  defp verify_connection_locked(opts) do
    with {:ok, _owner} <- require_owner(),
         {:ok, guide} <- sync_guide(),
         true <- not is_nil(guide.state.connection),
         true <- match?(%DateTime{}, guide.state.connection_confirmed_at) do
      if guide.state.connection_verified_at do
        with :ok <- align_fast_model(guide.state.connection.model) do
          {:ok, GuideAgent.snapshot(guide)}
        end
      else
        model = guide.state.connection.model

        with :ok <- Inference.verify(model, opts),
             :ok <- align_fast_model(model),
             {:ok, guide} <-
               GuideSession.transition(:connection_verified, %{
                 connection_verified_at: DateTime.utc_now()
               }) do
          {:ok, GuideAgent.snapshot(guide)}
        end
      end
    else
      false -> {:error, :invalid_transition}
      {:error, _reason} = error -> error
    end
  end

  defp begin_finish(%Jido.Agent{state: %{fsm: %{current: :ready}}} = guide),
    do: {:ok, GuideAgent.snapshot(guide)}

  defp begin_finish(%Jido.Agent{state: %{fsm: %{current: :model_verification}}}) do
    with {:ok, guide} <- GuideSession.transition(:finish_started) do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  defp begin_finish(_guide), do: {:error, :invalid_transition}

  defp complete_handoff(%Jido.Agent{state: %{fsm: %{current: :ready}}} = guide),
    do: {:ok, guide}

  defp complete_handoff(%Jido.Agent{state: %{fsm: %{current: :model_verification}}}),
    do: GuideSession.transition(:handoff_completed)

  defp complete_handoff(_guide), do: {:error, :invalid_transition}

  defp reconcile_owner(guide, nil), do: {:ok, GuideAgent.snapshot(guide)}

  defp reconcile_owner(%Jido.Agent{state: %{fsm: %{current: :owner_registration}}} = guide, owner) do
    with {:ok, guide} <-
           GuideSession.transition(
             :owner_registered,
             owner_data(owner, %{connection: guide.state.connection})
           ) do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  defp reconcile_owner(_guide, owner) do
    with {:ok, completed?} <- completion_value(),
         {:ok, guide} <- GuideSession.sync(completed?, owner) do
      {:ok, GuideAgent.snapshot(guide)}
    end
  end

  defp sync_guide do
    with {:ok, completed?} <- completion_value(),
         {:ok, owner} <- Accounts.owner() do
      GuideSession.sync(completed?, owner)
    end
  end

  defp completion_value do
    case Settings.resolve(@completion_key, default: false) do
      {:ok, value} when is_boolean(value) -> {:ok, value}
      {:ok, _invalid} -> {:error, :settings_storage_error}
      {:error, _reason} = error -> error
    end
  end

  defp fail_scan do
    _result = GuideSession.transition(:scan_failed)
    {:error, :scan_failed}
  end

  defp required_connection(connection) do
    with {:ok, connection} <- Connection.normalize(connection),
         false <- is_nil(connection) do
      {:ok, connection}
    else
      true -> {:error, :invalid_connection}
      {:error, _reason} = error -> error
    end
  end

  defp require_owner do
    case Accounts.owner() do
      {:ok, %User{} = owner} -> {:ok, owner}
      {:ok, nil} -> {:error, :owner_required}
      {:error, _reason} = error -> error
    end
  end

  if @authentication_profile == :desktop do
    defp selection_allowed(nil), do: :ok
  else
    defp selection_allowed(nil), do: {:error, :owner_required}
  end

  defp selection_allowed(%User{}), do: :ok

  defp align_fast_model(model) do
    case Inference.configured_model(:fast) do
      {:ok, ^model} -> :ok
      _other -> Inference.configure_model(:fast, model, allow_unavailable?: true)
    end
  end

  defp owner_data(nil, attrs), do: Map.put(attrs, :owner_registered?, false)

  defp owner_data(%User{} = owner, attrs) do
    Map.merge(attrs, %{
      owner_registered?: true,
      owner_name: owner.name,
      owner_email: to_string(owner.email)
    })
  end

  defp normalize_agent_name(nil), do: {:ok, "Jido"}

  defp normalize_agent_name(agent_name) when is_binary(agent_name) do
    case String.trim(agent_name) do
      "" -> {:ok, "Jido"}
      value when byte_size(value) <= 200 -> {:ok, value}
      _value -> {:error, :invalid_agent_name}
    end
  end

  defp normalize_agent_name(_agent_name), do: {:error, :invalid_agent_name}

  defp normalize_owner_name(name) when is_binary(name) do
    case String.trim(name) do
      value when value != "" and byte_size(value) <= 200 -> {:ok, value}
      _value -> {:error, :invalid_owner_name}
    end
  end

  defp normalize_owner_name(_name), do: {:error, :invalid_owner_name}

  defp normalize_owner_email(email) when is_binary(email) do
    email = email |> String.trim() |> String.downcase()

    if byte_size(email) <= 320 and Regex.match?(~r/\A[^\s@]+@[^\s@]+\z/, email),
      do: {:ok, email},
      else: {:error, :invalid_owner_email}
  end

  defp normalize_owner_email(_email), do: {:error, :invalid_owner_email}
end

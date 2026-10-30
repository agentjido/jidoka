defmodule Jidoka.Onboarding do
  use Boundary,
    deps: [
      Jidoka.{Accounts, Agents, Authentication, Capabilities, Chat, Inference, Repo, Storage}
    ],
    exports: [Access, GuideAgent, ScanResult, Snapshot]

  @moduledoc "Durable coordinator for the one global Jidoka onboarding workflow."

  alias Jidoka.{Accounts, Inference}
  alias Jidoka.Accounts.User

  alias Jidoka.Onboarding.{
    Access,
    AgentProvisioner,
    Connection,
    Conversation,
    ScanResult,
    Snapshot,
    State,
    Store
  }

  @verification_lock :connection_verification
  @transaction_error_key {__MODULE__, :transaction_error}

  @type error ::
          :invalid_agent_name
          | :invalid_connection
          | :invalid_owner_email
          | :invalid_owner_name
          | :invalid_transition
          | :owner_required
          | :accounts_storage_error
          | :onboarding_storage_error
          | :settings_storage_error
          | :scan_failed
          | Inference.probe_error()

  @doc "Creates the global workflow record if it does not exist."
  @spec initialize() :: {:ok, Snapshot.t()} | {:error, error()}
  def initialize do
    with {:ok, state} <- Store.initialize() do
      snapshot_from(state)
    end
  end

  @doc "Returns the current safe workflow view and repairs a missed owner milestone."
  @spec snapshot() :: {:ok, Snapshot.t()} | {:error, error()}
  def snapshot do
    with {:ok, state} <- current_state() do
      snapshot_from(state)
    end
  end

  @doc "Returns the trusted global access decision for one product surface."
  @spec access(Access.surface(), User.t() | nil) :: Access.decision()
  def access(surface, user \\ nil) do
    case snapshot() do
      {:ok, snapshot} -> Access.decide(surface, snapshot, user, Jidoka.Authentication.profile())
      {:error, _reason} -> {:deny, :access_denied}
    end
  end

  @doc "Starts the guide and stores only the normalized agent name."
  @spec start(String.t() | nil) :: {:ok, Snapshot.t()} | {:error, error()}
  def start(agent_name \\ "Jido") do
    with {:ok, agent_name} <- normalize_agent_name(agent_name),
         {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      cond do
        state.phase == :welcome and is_nil(state.started_at) ->
          update(state, :start, %{agent_name: agent_name}, owner, fn current ->
            current.agent_name == agent_name and not is_nil(current.started_at)
          end)

        state.agent_name == agent_name and not is_nil(state.started_at) ->
          {:ok, to_snapshot(state, not is_nil(owner))}

        true ->
          {:error, :invalid_transition}
      end
    end
  end

  @doc "Runs the transient system scan and stores only its normalized recommendation."
  @spec scan(keyword()) :: {:ok, ScanResult.t()} | {:error, error()}
  def scan(opts \\ []) do
    raw_scan = Keyword.get_lazy(opts, :scan, &Inference.scan/0)
    assessment = Inference.assess(raw_scan, opts)

    with {:ok, _snapshot} <- persist_scan(assessment.recommendation),
         {:ok, snapshot} <- reconcile_owner() do
      {:ok,
       %ScanResult{
         snapshot: snapshot,
         findings: assessment.findings,
         models: assessment.models,
         recommendation: assessment.recommendation
       }}
    end
  rescue
    _exception -> {:error, :scan_failed}
  catch
    _kind, _reason -> {:error, :scan_failed}
  end

  @doc "Stores one normalized scan decision. Raw findings are never accepted or persisted."
  @spec record_scan(map() | nil) :: {:ok, Snapshot.t()} | {:error, error()}
  def record_scan(connection) do
    with {:ok, connection} <- Connection.normalize(connection),
         {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      attrs = Connection.attributes(connection)

      cond do
        state.phase == :welcome and not is_nil(state.started_at) ->
          update(state, :record_scan, attrs, owner, fn current ->
            not is_nil(current.scan_completed_at)
          end)

        not is_nil(state.scan_completed_at) and Connection.matches?(state, connection) ->
          with {:ok, state} <- reconcile_owner(state, owner) do
            {:ok, to_snapshot(state, not is_nil(owner))}
          end

        true ->
          {:error, :invalid_transition}
      end
    end
  end

  @doc "Reconciles the owner milestone after registration or sign-in."
  @spec reconcile_owner() :: {:ok, Snapshot.t()} | {:error, error()}
  def reconcile_owner do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner(),
         {:ok, state} <- reconcile_owner(state, owner) do
      {:ok, to_snapshot(state, not is_nil(owner))}
    end
  end

  @doc "Confirms the model choice before owner registration."
  @spec confirm_connection(map()) :: {:ok, Snapshot.t()} | {:error, error()}
  def confirm_connection(connection) do
    with {:ok, connection} <- Connection.normalize(connection),
         false <- is_nil(connection),
         {:ok, state} <- current_state(),
         true <- Connection.matches?(state, connection),
         {:ok, owner} <- Accounts.owner() do
      cond do
        not is_nil(state.connection_confirmed_at) ->
          {:ok, to_snapshot(state, not is_nil(owner))}

        state.phase in [:owner_required, :provisioning] and
            is_nil(state.connection_verified_at) ->
          update(state, :confirm_connection, %{}, owner, fn current ->
            not is_nil(current.connection_confirmed_at)
          end)

        true ->
          {:error, :invalid_transition}
      end
    else
      false -> {:error, :invalid_connection}
      {:error, _reason} = error -> error
    end
  end

  @doc "Selects and confirms one normalized connection in one transaction."
  @spec choose_connection(map()) :: {:ok, Snapshot.t()} | {:error, error()}
  def choose_connection(connection) do
    with {:ok, connection} <- Connection.normalize(connection),
         false <- is_nil(connection) do
      transact_connection_choice(connection)
    else
      true -> {:error, :invalid_connection}
      {:error, _reason} = error -> error
    end
  end

  @doc "Claims the one local owner and advances onboarding in one transaction."
  @spec claim_local_owner(String.t(), String.t()) ::
          {:ok, %{owner: User.t(), snapshot: Snapshot.t()}} | {:error, error() | term()}
  def claim_local_owner(name, email) do
    with {:ok, name} <- normalize_owner_name(name),
         {:ok, email} <- normalize_owner_email(email) do
      transact_owner_claim(name, email)
    end
  end

  @doc "Stores a normalized connection selection before verification."
  @spec select_connection(map()) :: {:ok, Snapshot.t()} | {:error, error()}
  def select_connection(connection) do
    with {:ok, connection} <- Connection.normalize(connection),
         false <- is_nil(connection),
         {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      cond do
        state.phase == :owner_required and is_nil(owner) and
            not ownerless_selection_allowed?() ->
          {:error, :owner_required}

        state.phase == :owner_required and is_nil(state.connection_confirmed_at) ->
          update(
            state,
            :choose_connection,
            Connection.attributes(connection),
            owner,
            fn current ->
              Connection.matches?(current, connection)
            end
          )

        state.phase == :owner_required and Connection.matches?(state, connection) ->
          {:ok, to_snapshot(state, not is_nil(owner))}

        state.phase == :connection_required and is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :connection_required ->
          update(
            state,
            :select_connection,
            Connection.attributes(connection),
            owner,
            fn current ->
              Connection.matches?(current, connection)
            end
          )

        state.phase == :provisioning and is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and is_nil(state.connection_verified_at) ->
          update(
            state,
            :choose_connection,
            Connection.attributes(connection),
            owner,
            fn current ->
              Connection.matches?(current, connection)
            end
          )

        state.phase in [:provisioning, :complete] and Connection.matches?(state, connection) ->
          {:ok, to_snapshot(state, not is_nil(owner))}

        true ->
          {:error, :invalid_transition}
      end
    else
      true -> {:error, :invalid_connection}
      {:error, _reason} = error -> error
    end
  end

  @doc "Verifies the selected compatible model with one bounded live probe."
  @spec verify_connection(keyword()) :: {:ok, Snapshot.t()} | {:error, error()}
  def verify_connection(opts \\ []) do
    :global.trans({{__MODULE__, @verification_lock}, self()}, fn ->
      verify_connection_locked(opts)
    end)
  end

  @doc "Returns an unverified connection to provider selection."
  @spec reset_connection() :: {:ok, Snapshot.t()} | {:error, error()}
  def reset_connection do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      cond do
        is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and is_nil(state.connection_verified_at) ->
          update(state, :reset_connection, %{}, owner, fn current ->
            current.phase == :connection_required and not Connection.present?(current)
          end)

        state.phase == :connection_required ->
          {:ok, to_snapshot(state, true)}

        true ->
          {:error, :invalid_transition}
      end
    end
  end

  @doc "Provisions the permanent Jido Agent from the verified onboarding decision."
  @spec provision_agent() :: {:ok, Jidoka.Agents.agent_view()} | {:error, error() | term()}
  def provision_agent do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      cond do
        state.phase not in [:provisioning, :complete] ->
          {:error, :invalid_transition}

        is_nil(owner) ->
          {:error, :owner_required}

        is_nil(state.connection_verified_at) ->
          {:error, :invalid_transition}

        true ->
          AgentProvisioner.provision(state.agent_name)
      end
    end
  end

  @doc "Starts the durable onboarding chat after the selected model is verified."
  @spec start_agent_chat(keyword()) :: {:ok, map()} | {:error, error() | term()}
  def start_agent_chat(opts \\ []) do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      cond do
        state.phase != :provisioning ->
          {:error, :invalid_transition}

        is_nil(owner) ->
          {:error, :owner_required}

        is_nil(state.connection_verified_at) ->
          {:error, :invalid_transition}

        true ->
          with {:ok, _agent} <-
                 AgentProvisioner.provision(state.agent_name) do
            Conversation.handoff(owner, to_snapshot(state, true), opts)
          end
      end
    end
  end

  @doc "Completes the global workflow after the permanent Jido Agent is ready."
  @spec complete() :: {:ok, Snapshot.t()} | {:error, error()}
  def complete do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      cond do
        state.phase == :complete ->
          {:ok, to_snapshot(state, not is_nil(owner))}

        state.phase == :provisioning and not is_nil(state.connection_verified_at) and
            is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and not is_nil(state.connection_verified_at) ->
          with {:ok, _agent} <-
                 AgentProvisioner.provision(state.agent_name),
               {:ok, _owner} <- complete_owner_audit(owner) do
            complete_state(state, owner)
          else
            {:error, _reason} = error -> error
          end

        true ->
          {:error, :invalid_transition}
      end
    end
  end

  @doc "Returns true only when the global workflow authority is complete."
  @spec complete?() :: boolean()
  def complete? do
    match?({:ok, %Snapshot{phase: :complete}}, snapshot())
  end

  defp persist_scan(recommendation) do
    with {:ok, snapshot} <- snapshot() do
      case {snapshot.phase, recommendation} do
        {:welcome, recommendation} ->
          record_scan(recommendation)

        {:connection_required, nil} ->
          {:ok, snapshot}

        {:connection_required, recommendation} ->
          select_connection(recommendation)

        {:provisioning, recommendation} when not is_nil(recommendation) ->
          select_connection(recommendation)

        {_phase, _recommendation} ->
          {:ok, snapshot}
      end
    end
  end

  defp current_state, do: Store.get()

  defp claim_local_owner_transaction(name, email) do
    with {:ok, state} <- current_state(),
         {:ok, nil} <- Accounts.owner(),
         true <- state.phase in [:owner_required, :provisioning],
         {:ok, state} <-
           update_state(state, :record_owner_claim, %{owner_name: name, owner_email: email}),
         {:ok, owner} <- Accounts.claim_local_owner(name, email),
         {:ok, state} <- reconcile_owner(state, owner) do
      {state, owner}
    else
      {:ok, %User{}} -> halt_transaction(:invalid_transition)
      false -> halt_transaction(:invalid_transition)
      {:error, reason} -> halt_transaction(reason)
    end
  end

  defp transact_connection_choice(connection) do
    Process.delete(@transaction_error_key)

    result =
      Ash.transact([User, State], fn ->
        with {:ok, %Snapshot{}} <- select_connection(connection),
             {:ok, %Snapshot{} = snapshot} <- confirm_connection(connection) do
          snapshot
        else
          {:error, reason} -> halt_transaction(reason)
        end
      end)

    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, %Snapshot{} = snapshot} -> {:ok, snapshot}
      {:error, _reason} when not is_nil(original_error) -> {:error, original_error}
      {:error, _reason} -> {:error, :onboarding_storage_error}
    end
  after
    Process.delete(@transaction_error_key)
  end

  defp transact_owner_claim(name, email) do
    Process.delete(@transaction_error_key)

    result =
      Ash.transact([User, State], fn -> claim_local_owner_transaction(name, email) end)

    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, {%State{} = state, %User{} = owner}} ->
        {:ok, %{owner: owner, snapshot: to_snapshot(state, true)}}

      {:error, _reason} when not is_nil(original_error) ->
        {:error, original_error}

      {:error, _reason} ->
        {:error, :onboarding_storage_error}
    end
  after
    Process.delete(@transaction_error_key)
  end

  defp halt_transaction(reason) do
    Process.put(@transaction_error_key, reason)
    {:error, reason}
  end

  defp ownerless_selection_allowed? do
    :jidoka
    |> Application.fetch_env!(:authentication)
    |> Map.fetch!(:profile)
    |> Kernel.==(:desktop)
  end

  defp snapshot_from(state) do
    with {:ok, owner} <- Accounts.owner(),
         {:ok, state} <- reconcile_owner(state, owner) do
      {:ok, to_snapshot(state, not is_nil(owner))}
    end
  end

  defp reconcile_owner(state, nil), do: {:ok, state}

  defp reconcile_owner(state, %User{} = owner) do
    with {:ok, _owner} <- sync_owner_name(owner, state.owner_name) do
      reconcile_owner_phase(state)
    end
  end

  defp reconcile_owner_phase(%State{phase: :owner_required} = state) do
    action =
      if Connection.present?(state), do: :owner_with_connection, else: :owner_without_connection

    case update_state(state, action, %{}) do
      {:ok, state} ->
        {:ok, state}

      {:error, _reason} ->
        with {:ok, current} <- Store.get() do
          if current.phase in [:connection_required, :provisioning, :complete],
            do: {:ok, current},
            else: {:error, :invalid_transition}
        end
    end
  end

  defp reconcile_owner_phase(state), do: {:ok, state}

  defp sync_owner_name(owner, nil), do: {:ok, owner}
  defp sync_owner_name(%User{name: name} = owner, name), do: {:ok, owner}
  defp sync_owner_name(owner, name), do: Accounts.set_name(owner, name)

  defp verify_connection_locked(opts) do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- Accounts.owner() do
      cond do
        state.phase == :provisioning and is_nil(state.connection_verified_at) and is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and is_nil(state.connection_confirmed_at) ->
          {:error, :invalid_transition}

        state.phase == :provisioning and is_nil(state.connection_verified_at) ->
          with :ok <- Inference.verify(state.connection_model, opts),
               :ok <- align_fast_model(state.connection_model) do
            update(state, :mark_connection_verified, %{}, owner, fn current ->
              not is_nil(current.connection_verified_at)
            end)
          end

        state.phase in [:provisioning, :complete] and
            not is_nil(state.connection_verified_at) ->
          with :ok <- align_fast_model(state.connection_model) do
            {:ok, to_snapshot(state, not is_nil(owner))}
          end

        true ->
          {:error, :invalid_transition}
      end
    end
  end

  defp update(state, action, attrs, owner, completed?) do
    case update_state(state, action, attrs) do
      {:ok, state} -> {:ok, to_snapshot(state, not is_nil(owner))}
      {:error, _reason} -> recover_update(owner, completed?)
    end
  end

  defp align_fast_model(model) do
    case Inference.configured_model(:fast) do
      {:ok, ^model} -> :ok
      _other -> Inference.configure_model(:fast, model, allow_unavailable?: true)
    end
  end

  defp recover_update(owner, completed?) do
    case Store.get() do
      {:ok, %State{} = current} ->
        if completed?.(current),
          do: {:ok, to_snapshot(current, not is_nil(owner))},
          else: {:error, :invalid_transition}

      _error ->
        {:error, :invalid_transition}
    end
  end

  defp complete_state(state, owner) do
    case update_state(state, :complete, %{}) do
      {:ok, state} ->
        {:ok, to_snapshot(state, true)}

      {:error, _reason} ->
        with {:ok, current} <- Store.get() do
          if current.phase == :complete,
            do: {:ok, to_snapshot(current, not is_nil(owner))},
            else: {:error, :invalid_transition}
        end
    end
  end

  defp update_state(state, action, attrs) do
    Store.update(state, action, attrs)
  end

  defp complete_owner_audit(%User{onboarding_completed_at: %DateTime{}} = owner), do: {:ok, owner}
  defp complete_owner_audit(owner), do: Accounts.complete_onboarding(owner)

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

  defp to_snapshot(state, owner_registered?) do
    %Snapshot{
      phase: state.phase,
      agent_name: state.agent_name,
      started_at: state.started_at,
      scan_completed_at: state.scan_completed_at,
      connection: snapshot_connection(state),
      connection_confirmed_at: state.connection_confirmed_at,
      connection_verified_at: state.connection_verified_at,
      owner_name: state.owner_name,
      owner_email: state.owner_email && to_string(state.owner_email),
      completed_at: state.completed_at,
      owner_registered?: owner_registered?
    }
  end

  defp snapshot_connection(state) do
    if Connection.present?(state) do
      %{
        source: state.connection_source,
        provider: state.connection_provider,
        model: state.connection_model
      }
    end
  end
end

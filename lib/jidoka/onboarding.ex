defmodule Jidoka.Onboarding do
  @moduledoc "Durable coordinator for the one global Jidoka onboarding workflow."

  alias Jidoka.{AIConnections, Accounts}
  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.{Access, AgentProvisioner, Domain, Snapshot, State}

  @global_id "global"
  @connection_sources [:environment, :stored, :local]
  @verification_lock :connection_verification

  defmodule Snapshot do
    @moduledoc "A safe view of the global onboarding workflow."

    @enforce_keys [:phase, :agent_name, :owner_registered?]
    defstruct [
      :phase,
      :agent_name,
      :started_at,
      :scan_completed_at,
      :connection,
      :connection_verified_at,
      :completed_at,
      :owner_registered?
    ]

    @type connection :: %{
            source: :environment | :stored | :local,
            provider: String.t(),
            model: String.t()
          }

    @type t :: %__MODULE__{
            phase: :welcome | :owner_required | :connection_required | :provisioning | :complete,
            agent_name: String.t(),
            started_at: DateTime.t() | nil,
            scan_completed_at: DateTime.t() | nil,
            connection: connection() | nil,
            connection_verified_at: DateTime.t() | nil,
            completed_at: DateTime.t() | nil,
            owner_registered?: boolean()
          }
  end

  defmodule ScanResult do
    @moduledoc "A transient, display-safe result from the deterministic system scan."

    @enforce_keys [:snapshot, :findings, :models, :recommendation]
    defstruct [:snapshot, :findings, :models, :recommendation]

    @type t :: %__MODULE__{
            snapshot: Snapshot.t(),
            findings: [AIConnections.Assessment.finding()],
            models: [AIConnections.Assessment.model()],
            recommendation: AIConnections.Assessment.recommendation() | nil
          }
  end

  @type error ::
          :invalid_agent_name
          | :invalid_connection
          | :invalid_transition
          | :owner_required
          | :scan_failed
          | AIConnections.probe_error()
          | Ash.Error.t()

  @doc "Creates the global workflow record if it does not exist."
  @spec initialize() :: {:ok, Snapshot.t()} | {:error, error()}
  def initialize do
    with {:ok, state} <- initialize_state() do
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
         {:ok, owner} <- owner() do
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
    raw_scan = Keyword.get_lazy(opts, :scan, &AIConnections.scan/0)
    assessment = AIConnections.assess(raw_scan, opts)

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
    with {:ok, connection} <- normalize_connection(connection),
         {:ok, state} <- current_state(),
         {:ok, owner} <- owner() do
      attrs = connection_attributes(connection)

      cond do
        state.phase == :welcome and not is_nil(state.started_at) ->
          update(state, :record_scan, attrs, owner, fn current ->
            not is_nil(current.scan_completed_at)
          end)

        not is_nil(state.scan_completed_at) and same_connection?(state, connection) ->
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
         {:ok, owner} <- owner(),
         {:ok, state} <- reconcile_owner(state, owner) do
      {:ok, to_snapshot(state, not is_nil(owner))}
    end
  end

  @doc "Stores a normalized connection selection after the owner is present."
  @spec select_connection(map()) :: {:ok, Snapshot.t()} | {:error, error()}
  def select_connection(connection) do
    with {:ok, connection} <- normalize_connection(connection),
         false <- is_nil(connection),
         {:ok, state} <- current_state(),
         {:ok, owner} <- owner() do
      cond do
        state.phase == :connection_required and is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :connection_required ->
          update(
            state,
            :select_connection,
            connection_attributes(connection),
            owner,
            fn current ->
              same_connection?(current, connection)
            end
          )

        state.phase == :provisioning and is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and is_nil(state.connection_verified_at) ->
          update(
            state,
            :choose_connection,
            connection_attributes(connection),
            owner,
            fn current ->
              same_connection?(current, connection)
            end
          )

        state.phase in [:provisioning, :complete] and same_connection?(state, connection) ->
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
         {:ok, owner} <- owner() do
      cond do
        is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and is_nil(state.connection_verified_at) ->
          update(state, :reset_connection, %{}, owner, fn current ->
            current.phase == :connection_required and not has_connection?(current)
          end)

        state.phase == :connection_required ->
          {:ok, to_snapshot(state, true)}

        true ->
          {:error, :invalid_transition}
      end
    end
  end

  @doc "Provisions the permanent Jido Actor from the verified onboarding decision."
  @spec provision_agent() :: {:ok, Jidoka.Actors.actor_view()} | {:error, error() | term()}
  def provision_agent do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- owner() do
      cond do
        state.phase not in [:provisioning, :complete] ->
          {:error, :invalid_transition}

        is_nil(owner) ->
          {:error, :owner_required}

        is_nil(state.connection_verified_at) ->
          {:error, :invalid_transition}

        true ->
          AgentProvisioner.provision(state.agent_name, state.connection_model)
      end
    end
  end

  @doc "Completes the global workflow after the permanent Jido Actor is ready."
  @spec complete() :: {:ok, Snapshot.t()} | {:error, error()}
  def complete do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- owner() do
      cond do
        state.phase == :complete ->
          {:ok, to_snapshot(state, not is_nil(owner))}

        state.phase == :provisioning and not is_nil(state.connection_verified_at) and
            is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and not is_nil(state.connection_verified_at) ->
          with {:ok, _actor} <-
                 AgentProvisioner.provision(state.agent_name, state.connection_model),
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

  defp initialize_state do
    State
    |> Ash.Changeset.for_create(:initialize_state, %{})
    |> Ash.create(
      domain: Domain,
      authorize?: false,
      upsert?: true,
      upsert_fields: [],
      return_skipped_upsert?: true,
      touch_update_defaults?: false
    )
  end

  defp current_state do
    case Ash.get(State, @global_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> initialize_state()
      {:ok, %State{} = state} -> {:ok, state}
      {:error, _reason} = error -> error
    end
  end

  defp owner do
    query =
      User
      |> Ash.Query.select([:id, :onboarding_completed_at])
      |> Ash.Query.limit(1)

    case Ash.read(query, domain: Jidoka.Accounts.Domain, authorize?: false) do
      {:ok, []} -> {:ok, nil}
      {:ok, [owner | _rest]} -> {:ok, owner}
      {:error, reason} -> {:error, reason}
    end
  end

  defp snapshot_from(state) do
    with {:ok, owner} <- owner(),
         {:ok, state} <- reconcile_owner(state, owner) do
      {:ok, to_snapshot(state, not is_nil(owner))}
    end
  end

  defp reconcile_owner(state, nil), do: {:ok, state}

  defp reconcile_owner(%State{phase: :owner_required} = state, %User{}) do
    action =
      if has_connection?(state), do: :owner_with_connection, else: :owner_without_connection

    case update_state(state, action, %{}) do
      {:ok, state} ->
        {:ok, state}

      {:error, _reason} ->
        with {:ok, current} <- Ash.get(State, @global_id, domain: Domain, authorize?: false) do
          if current.phase in [:connection_required, :provisioning, :complete],
            do: {:ok, current},
            else: {:error, :invalid_transition}
        end
    end
  end

  defp reconcile_owner(state, %User{}), do: {:ok, state}

  defp verify_connection_locked(opts) do
    with {:ok, state} <- current_state(),
         {:ok, owner} <- owner() do
      cond do
        state.phase == :provisioning and is_nil(state.connection_verified_at) and is_nil(owner) ->
          {:error, :owner_required}

        state.phase == :provisioning and is_nil(state.connection_verified_at) ->
          with :ok <- AIConnections.verify(state.connection_model, opts) do
            update(state, :mark_connection_verified, %{}, owner, fn current ->
              not is_nil(current.connection_verified_at)
            end)
          end

        state.phase in [:provisioning, :complete] and
            not is_nil(state.connection_verified_at) ->
          {:ok, to_snapshot(state, not is_nil(owner))}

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

  defp recover_update(owner, completed?) do
    case Ash.get(State, @global_id, domain: Domain, authorize?: false) do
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
        with {:ok, current} <- Ash.get(State, @global_id, domain: Domain, authorize?: false) do
          if current.phase == :complete,
            do: {:ok, to_snapshot(current, not is_nil(owner))},
            else: {:error, :invalid_transition}
        end
    end
  end

  defp update_state(state, action, attrs) do
    state
    |> Ash.Changeset.for_update(action, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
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

  defp normalize_connection(nil), do: {:ok, nil}

  defp normalize_connection(connection) when is_map(connection) do
    with {:ok, source} <- normalize_source(fetch(connection, :source)),
         {:ok, provider} <- normalize_provider(fetch(connection, :provider)),
         {:ok, model} <- normalize_identifier(fetch(connection, :model), 512) do
      {:ok, %{source: source, provider: provider, model: model}}
    else
      _error -> {:error, :invalid_connection}
    end
  end

  defp normalize_connection(_connection), do: {:error, :invalid_connection}

  defp normalize_source(source) when source in @connection_sources, do: {:ok, source}

  defp normalize_source(source) when is_binary(source) do
    case source |> String.trim() |> String.downcase() do
      "environment" -> {:ok, :environment}
      "stored" -> {:ok, :stored}
      "local" -> {:ok, :local}
      _source -> {:error, :invalid_connection}
    end
  end

  defp normalize_source(_source), do: {:error, :invalid_connection}

  defp normalize_provider(value) do
    with {:ok, value} <- normalize_identifier(value, 255) do
      {:ok, String.downcase(value)}
    end
  end

  defp normalize_identifier(value, max_length) when is_atom(value) do
    value |> Atom.to_string() |> normalize_identifier(max_length)
  end

  defp normalize_identifier(value, max_length) when is_binary(value) do
    value = String.trim(value)

    if value != "" and byte_size(value) <= max_length,
      do: {:ok, value},
      else: {:error, :invalid_connection}
  end

  defp normalize_identifier(_value, _max_length), do: {:error, :invalid_connection}

  defp fetch(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp connection_attributes(nil) do
    %{connection_source: nil, connection_provider: nil, connection_model: nil}
  end

  defp connection_attributes(connection) do
    %{
      connection_source: connection.source,
      connection_provider: connection.provider,
      connection_model: connection.model
    }
  end

  defp has_connection?(state) do
    not is_nil(state.connection_source) and not is_nil(state.connection_provider) and
      not is_nil(state.connection_model)
  end

  defp same_connection?(state, nil), do: not has_connection?(state)

  defp same_connection?(state, connection) do
    state.connection_source == connection.source and
      state.connection_provider == connection.provider and
      state.connection_model == connection.model
  end

  defp to_snapshot(state, owner_registered?) do
    %Snapshot{
      phase: state.phase,
      agent_name: state.agent_name,
      started_at: state.started_at,
      scan_completed_at: state.scan_completed_at,
      connection: snapshot_connection(state),
      connection_verified_at: state.connection_verified_at,
      completed_at: state.completed_at,
      owner_registered?: owner_registered?
    }
  end

  defp snapshot_connection(state) do
    if has_connection?(state) do
      %{
        source: state.connection_source,
        provider: state.connection_provider,
        model: state.connection_model
      }
    end
  end
end

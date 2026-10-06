defmodule Jidoka.Agents.Store do
  @moduledoc """
  Closed persistence boundary for Agent definitions.

  Ash Resources, Ash errors, Repos, and adapter details must not leave this
  module or its backend modules.
  """

  import Ecto.Query, only: [from: 2]
  require Ash.Query

  alias Jidoka.Agents.{Agent, AgentEvent, Domain, Error, Lowerer, Lowering, Projection}
  alias Jidoka.Agents.Legacy.Agent, as: LegacyAgent
  alias Jidoka.Agents.StoredAgent

  @storage Application.compile_env!(:jidoka, :storage)
  @backend if(@storage.target == :server,
             do: Jidoka.Agents.Store.Postgres,
             else: Jidoka.Agents.Store.Sqlite
           )
  @resources [AgentEvent, Agent]
  @subject_type "agent"
  @created "agent.created"
  @started "agent.started"
  @event_version 1
  @transaction_error_key {__MODULE__, :transaction_error}

  @doc "Returns one stored Agent."
  @spec get(String.t()) :: {:ok, StoredAgent.t()} | {:error, :agent_not_found | Error.t()}
  def get(id) when is_binary(id) do
    if valid_id?(id) do
      case Ash.get(Agent, id, domain: Domain, authorize?: false, not_found_error?: false) do
        {:ok, nil} -> compare_get(id, nil)
        {:ok, resource} -> compare_get(id, StoredAgent.from_record(resource))
        {:error, _error} -> {:error, Error.storage()}
      end
    else
      {:error, :agent_not_found}
    end
  rescue
    _exception -> {:error, Error.storage()}
  end

  def get(_id), do: {:error, :agent_not_found}

  @doc "Lists all stored Agents in identity order."
  @spec list() :: {:ok, [StoredAgent.t()]} | {:error, Error.t()}
  def list do
    Agent
    |> Ash.Query.sort(:id)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, resources} -> compare_list(:list, Enum.map(resources, &StoredAgent.from_record/1))
      {:error, _error} -> {:error, Error.storage()}
    end
  rescue
    _exception -> {:error, Error.storage()}
  end

  @doc "Lists enabled stored Agents in identity order."
  @spec enabled() :: {:ok, [StoredAgent.t()]} | {:error, Error.t()}
  def enabled do
    Agent
    |> Ash.Query.filter(enabled: true)
    |> Ash.Query.sort(:id)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, resources} -> compare_list(:enabled, Enum.map(resources, &StoredAgent.from_record/1))
      {:error, _error} -> {:error, Error.storage()}
    end
  rescue
    _exception -> {:error, Error.storage()}
  end

  @doc "Appends an Agent definition event and creates its disabled projection."
  @spec save(map() | Lowering.t(), keyword()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def save(attrs, opts \\ [])

  def save(attrs, opts) when is_map(attrs) and not is_struct(attrs) and is_list(opts) do
    with {:ok, lowering} <- Lowerer.lower(attrs), do: save(lowering, opts)
  end

  def save(%Lowering{} = lowering, opts) when is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([lowering.id]),
           {:ok, agent} <- save_in_transaction(lowering, opts) do
        agent
      end
    end)
    |> stored_result()
  end

  def save(_attrs, _opts), do: {:error, :invalid_agent_document}

  @doc "Appends a start event once and enables the Agent projection."
  @spec start(String.t(), keyword()) :: {:ok, StoredAgent.t()} | {:error, term()}
  def start(id, opts \\ [])

  def start(id, opts) when is_binary(id) and is_list(opts) do
    result =
      transact(fn ->
        with :ok <- @backend.lock_writer([id]),
             {:ok, agent} <- read_for_update(id) do
          if agent.enabled do
            agent
          else
            start_in_transaction(agent, opts)
          end
        end
      end)
      |> stored_result()

    case result do
      {:error, %Error{}} = error ->
        case get(id) do
          {:ok, %StoredAgent{enabled: true} = agent} -> {:ok, agent}
          _other -> error
        end

      other ->
        other
    end
  end

  def start(_id, _opts), do: {:error, :agent_not_found}

  @doc "Creates and enables every missing Agent in one transaction."
  @spec import_missing([Lowering.t()], keyword()) :: :ok | {:error, term()}
  def import_missing(lowerings, opts \\ []) when is_list(lowerings) and is_list(opts) do
    ids = lowerings |> Enum.map(& &1.id) |> Enum.sort()

    transact(fn ->
      with :ok <- @backend.lock_writer(ids),
           {:ok, existing_ids} <- existing_ids(ids),
           :ok <- import_lowerings(lowerings, existing_ids, opts) do
        :ok
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, _reason} = error -> error
    end
  end

  @doc "Rebuilds the Agent projection from the complete accepted event stream."
  @spec rebuild(keyword()) ::
          {:ok, %{agents: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild(opts \\ []) when is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_rebuild(),
           {:ok, events} <- read_events(),
           {:ok, agents} <- replay(events),
           :ok <- replace_projection(agents, opts) do
        %{agents: length(agents), events: length(events)}
      end
    end)
  end

  @doc false
  @spec transaction_contract() :: :ok | {:error, Error.t()}
  def transaction_contract do
    if @backend.transaction_contract?(Agent, AgentEvent, @storage.repo),
      do: :ok,
      else: {:error, Error.storage()}
  end

  defp save_in_transaction(lowering, opts) do
    activation = Keyword.get(opts, :activation, :lazy)
    attrs = agent_attributes(lowering, activation)

    with {:ok, _event} <- create_event(created_event(lowering, activation)),
         :ok <- run_step(opts, :after_event),
         {:ok, agent} <- create_agent(attrs),
         :ok <- run_step(opts, :after_projection) do
      {:ok, agent}
    end
  end

  defp start_in_transaction(agent, opts) do
    started_version = agent.version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: agent.id,
             subject_version: started_version,
             event_type: @started,
             event_version: @event_version,
             data: %{"enabled" => true},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, started} <- update_agent(agent, %{enabled: true, version: started_version}),
         :ok <- run_step(opts, :after_projection) do
      started
    end
  end

  defp created_event(lowering, activation) do
    %{
      subject_type: @subject_type,
      subject_id: lowering.id,
      subject_version: 1,
      event_type: @created,
      event_version: @event_version,
      data: %{
        "definition" => lowering.document,
        "enabled" => false,
        "activation" => Atom.to_string(activation)
      },
      metadata: %{}
    }
  end

  defp agent_attributes(lowering, activation) do
    document = lowering.document

    %{
      id: lowering.id,
      name: document["name"],
      description: document["description"],
      definition: Map.drop(document, ["id", "name", "description", "initial_state"]),
      initial_state: document["initial_state"],
      enabled: false,
      activation: activation,
      version: 1
    }
  end

  defp create_event(attrs) do
    AgentEvent
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp create_agent(attrs) do
    Agent
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp create_replayed_agent(%StoredAgent{} = agent) do
    changeset =
      Agent
      |> Ash.Changeset.for_create(
        :create,
        Map.take(Map.from_struct(agent), agent_attribute_keys())
      )
      |> Ash.Changeset.force_change_attribute(:inserted_at, agent.inserted_at)
      |> Ash.Changeset.force_change_attribute(:updated_at, agent.updated_at)

    Ash.create(changeset, domain: Domain, authorize?: false)
  end

  defp update_agent(agent, attrs) do
    agent
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
  end

  defp read_for_update(id) do
    case Ash.get(
           Agent,
           id,
           [domain: Domain, authorize?: false, not_found_error?: false] ++
             @backend.read_lock_options()
         ) do
      {:ok, nil} -> halt(:agent_not_found)
      {:ok, agent} -> {:ok, agent}
      {:error, _error} = error -> error
    end
  end

  defp existing_ids([]), do: {:ok, MapSet.new()}

  defp existing_ids(ids) do
    Agent
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, agents} -> {:ok, MapSet.new(agents, & &1.id)}
      {:error, _error} = error -> error
    end
  end

  defp import_lowerings(lowerings, existing_ids, opts) do
    Enum.reduce_while(lowerings, :ok, fn lowering, :ok ->
      if MapSet.member?(existing_ids, lowering.id) do
        {:cont, :ok}
      else
        case save_and_start_in_transaction(lowering, opts) do
          {:ok, _agent} -> {:cont, :ok}
          {:error, reason} -> {:halt, halt({:agent_import_failed, lowering.id, reason})}
        end
      end
    end)
  end

  defp save_and_start_in_transaction(lowering, opts) do
    with {:ok, agent} <- save_in_transaction(lowering, opts) do
      case start_in_transaction(agent, opts) do
        %Agent{} = started -> {:ok, started}
        {:error, _reason} = error -> error
      end
    end
  end

  defp read_events do
    AgentEvent
    |> Ash.Query.filter(subject_type: @subject_type)
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp replay(events) do
    case Projection.replay(events) do
      {:ok, agents} -> {:ok, agents}
      {:error, reason} -> halt(reason)
    end
  end

  defp replace_projection(agents, opts) do
    with {:ok, current} <- Ash.read(Agent, domain: Domain, authorize?: false),
         :ok <- destroy_agents(current),
         :ok <- run_step(opts, :after_projection_delete),
         :ok <- insert_agents(agents),
         :ok <- run_step(opts, :after_projection) do
      :ok
    end
  end

  defp destroy_agents(agents) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      case Ash.destroy(agent, domain: Domain, authorize?: false) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp insert_agents(agents) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      case create_replayed_agent(agent) do
        {:ok, _resource} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp transact(fun) do
    Process.delete(@transaction_error_key)

    result = Ash.transact(@resources, fun, timeout: 15_000)
    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, value} -> {:ok, value}
      {:error, _error} when not is_nil(original_error) -> {:error, original_error}
      {:error, error} -> {:error, normalize_error(error)}
    end
  after
    Process.delete(@transaction_error_key)
  end

  defp halt(reason) do
    Process.put(@transaction_error_key, reason)
    {:error, reason}
  end

  defp run_step(opts, step) do
    case Keyword.get(opts, :on_step) do
      nil ->
        :ok

      callback when is_function(callback, 1) ->
        case callback.(step) do
          :ok -> :ok
          {:error, reason} -> halt(reason)
          other -> halt({:invalid_store_step_result, step, other})
        end
    end
  end

  defp stored_result({:ok, %Agent{} = resource}),
    do: {:ok, StoredAgent.from_record(resource)}

  defp stored_result({:error, _reason} = error), do: error

  defp normalize_error(error) do
    if Ash.Error.ash_error?(error), do: Error.storage(), else: error
  end

  defp compare_get(id, stored) do
    legacy =
      Jidoka.Data.repo()
      |> apply(:get, [LegacyAgent, id])
      |> then(fn
        nil -> nil
        record -> StoredAgent.from_record(record)
      end)

    cond do
      is_nil(stored) and is_nil(legacy) -> {:error, :agent_not_found}
      equal?(stored, legacy) -> {:ok, stored}
      true -> {:error, Error.legacy_read_mismatch(:get)}
    end
  end

  defp compare_list(operation, stored) do
    query =
      case operation do
        :list -> from(agent in LegacyAgent, order_by: agent.id)
        :enabled -> from(agent in LegacyAgent, where: agent.enabled, order_by: agent.id)
      end

    legacy =
      Jidoka.Data.repo()
      |> apply(:all, [query])
      |> Enum.map(&StoredAgent.from_record/1)

    if equal?(stored, legacy),
      do: {:ok, stored},
      else: {:error, Error.legacy_read_mismatch(operation)}
  end

  defp equal?(left, right) when is_list(left) and is_list(right) do
    Enum.map(left, &StoredAgent.comparable/1) == Enum.map(right, &StoredAgent.comparable/1)
  end

  defp equal?(%StoredAgent{} = left, %StoredAgent{} = right) do
    StoredAgent.comparable(left) == StoredAgent.comparable(right)
  end

  defp equal?(left, right), do: left == right

  defp agent_attribute_keys do
    [:id, :name, :description, :definition, :initial_state, :enabled, :activation, :version]
  end

  defp valid_id?(id), do: byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
end

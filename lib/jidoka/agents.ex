defmodule Jidoka.Agents do
  @moduledoc """
  Runs data-defined Agent use cases against the root topology.

  This context records accepted definition events, maintains the rebuildable
  Agent projection, and joins desired product state to the Jido runtime. Jido
  owns live processes, accepted topology targets, and runtime checkpoints.
  """

  alias Jido.Agent.Authoring
  alias Jido.Signal
  alias Jido.Topology.Runtime
  alias Jidoka.Library
  alias Jidoka.Agents.{Error, Loader, Lowerer, Store, StoredAgent}

  @type agent_status :: :saved | :dormant | :running | :unavailable
  @type agent_view :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          required(:description) => String.t(),
          required(:source) => :data_defined,
          required(:status) => agent_status(),
          required(:document) => map(),
          required(:contract) => map(),
          required(:schema) => map(),
          required(:initial_state) => map(),
          required(:state) => map() | nil,
          required(:metadata) => map(),
          required(:operations) => [map()],
          required(:enabled) => boolean(),
          required(:activation) => :eager | :lazy,
          required(:error) => map() | nil
        }

  @doc "Saves and starts one Agent. A tagged error states when only persistence succeeded."
  @spec create(map(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def create(attrs, opts \\ []) do
    with {:ok, saved} <- save(attrs) do
      case start(saved.id, opts) do
        {:ok, _agent} = ok -> ok
        {:error, reason} -> {:error, {:agent_saved_but_not_started, saved.id, reason}}
      end
    end
  end

  @doc "Validates and saves one Agent definition without changing the runtime."
  @spec save(map()) :: {:ok, agent_view()} | {:error, term()}
  def save(attrs) do
    with {:ok, agent} <- Store.save(attrs),
         do: agent_view(agent)
  end

  @doc "Validates and returns the canonical form of one Agent document."
  @spec validate(map()) :: {:ok, map()} | {:error, term()}
  def validate(document) do
    with {:ok, lowering} <- Lowerer.lower(document), do: {:ok, lowering.document}
  end

  @doc "Imports and starts each missing Agent from a complete document set."
  @spec import_missing([map()]) :: :ok | {:error, term()}
  def import_missing(documents) when is_list(documents) do
    with {:ok, lowerings} <- lower_documents(documents),
         :ok <- unique_lowering_ids(lowerings),
         :ok <- Store.import_missing(lowerings) do
      :ok
    else
      {:error, _reason} = error -> error
    end
  end

  def import_missing(_documents),
    do: Authoring.error("Agent import requires a list of Agent documents")

  @doc "Records start intent, materializes saved definitions, and returns one Agent."
  @spec start(String.t(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def start(id, opts \\ [])

  def start(id, opts) when is_binary(id) and is_list(opts) do
    {jido, topology_id} = context(opts)

    with {:ok, _agent} <- Store.start(id),
         :ok <-
           Loader.load(
             jido: jido,
             topology_id: topology_id,
             timeout: Keyword.get(opts, :timeout, 60_000),
             on_step: Keyword.get(opts, :on_step)
           ) do
      get(id, opts)
    end
  end

  def start(_id, _opts), do: {:error, :agent_not_found}

  @doc "Loads enabled Agent definitions into one running topology."
  @spec load(keyword()) :: :ok | {:error, term()}
  def load(opts \\ []) when is_list(opts), do: Loader.load(opts)

  @doc "Rebuilds the current Agent projection from Agent events."
  @spec rebuild_projection() ::
          {:ok, %{agents: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_projection, do: Store.rebuild()

  @doc "Lists the stored Agents and their current runtime status."
  @spec list(keyword()) :: {:ok, [agent_view()]} | {:error, term()}
  def list(opts \\ []) do
    {jido, topology_id} = context(opts)

    with status when is_map(status) <- Runtime.status(jido, topology_id),
         %{definition: %{agents: members}} <- Runtime.target(jido, topology_id),
         {:ok, agents} <- Store.list(),
         {:ok, views} <-
           Authoring.traverse(agents, &view(&1, jido, topology_id, status, members)) do
      {:ok, views}
    else
      {:error, %Error{} = error} -> {:error, error}
      {:error, reason} -> topology_error(reason)
      _other -> topology_error(:topology_unavailable)
    end
  end

  @doc "Returns one stored Agent and its current runtime status."
  @spec get(String.t(), keyword()) :: {:ok, agent_view()} | {:error, term()}
  def get(id, opts \\ [])

  def get(id, opts) when is_binary(id) do
    {jido, topology_id} = context(opts)

    with {:ok, agent} <- Store.get(id),
         status when is_map(status) <- Runtime.status(jido, topology_id),
         %{definition: %{agents: members}} <- Runtime.target(jido, topology_id),
         {:ok, view} <- view(agent, jido, topology_id, status, members) do
      {:ok, view}
    else
      {:error, :agent_not_found} -> {:error, :agent_not_found}
      {:error, %Error{} = error} -> {:error, error}
      {:error, reason} -> topology_error(reason)
      _other -> topology_error(:topology_unavailable)
    end
  end

  def get(_id, _opts), do: {:error, :agent_not_found}

  @doc "Validates Action input and sends one Signal to a running Agent."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          Jido.AgentServer.signal_result() | {:error, term()}
  def call(id, signal_type, input, opts \\ [])

  def call(id, signal_type, input, opts)
      when is_binary(id) and is_binary(signal_type) and is_map(input) and is_list(opts) do
    {jido, topology_id} = context(opts)

    with {:ok, %StoredAgent{enabled: true} = agent} <- Store.get(id),
         {:ok, route} <- route(StoredAgent.document(agent), signal_type),
         {:ok, input} <-
           Library.normalize_input(
             route["action_id"],
             input,
             route["defaults"] || %{}
           ),
         {:ok, signal} <- Signal.new(signal_type, input, source: "/jidoka") do
      Runtime.call(jido, topology_id, id, signal, runtime_opts(opts))
    else
      {:ok, %StoredAgent{}} -> {:error, :agent_not_found}
      {:error, _reason} = error -> error
    end
  end

  def call(_id, _signal_type, _input, _opts),
    do: Authoring.error("Agent call requires string identity, string signal type, and map input")

  @doc "Returns the public status of the root Agent topology."
  @spec status(keyword()) :: map() | {:error, term()}
  def status(opts \\ []) do
    {jido, topology_id} = context(opts)

    case Runtime.status(jido, topology_id) do
      status when is_map(status) -> public_status(status)
      {:error, reason} -> topology_error(reason)
    end
  end

  defp route(%{"routes" => routes}, signal_type) when is_list(routes) do
    case Enum.find(routes, &(&1["signal_type"] == signal_type)) do
      nil -> {:error, :unknown_signal_type}
      route -> {:ok, route}
    end
  end

  defp route(_document, _signal_type), do: Authoring.error("Stored Agent routes are invalid")

  defp view(agent, jido, topology_id, status, members) do
    member = Runtime.whereis_member(jido, topology_id, agent.id)

    agent_view(agent,
      running?: is_pid(member),
      materialized?: Enum.any?(members, &(&1.key == agent.id)),
      topology_status: status,
      state: runtime_state(member)
    )
  end

  defp agent_view(%StoredAgent{} = agent, opts \\ []) do
    document = StoredAgent.document(agent)

    with {:ok, lowering} <- Lowerer.lower(document),
         {:ok, operations} <- operations(lowering.document["routes"]) do
      error = member_error(Keyword.get(opts, :topology_status), agent.id)
      contract = derived_contract(lowering, operations)

      {:ok,
       %{
         id: agent.id,
         name: agent.name,
         description: agent.description,
         source: :data_defined,
         status:
           agent_status(
             Keyword.get(opts, :running?, false),
             Keyword.get(opts, :materialized?, false),
             error
           ),
         document: lowering.document,
         contract: contract,
         schema: contract["schema"],
         initial_state: lowering.document["initial_state"],
         state: Keyword.get(opts, :state),
         metadata: lowering.document["metadata"],
         operations: operations,
         enabled: agent.enabled,
         activation: agent.activation,
         error: error
       }}
    else
      {:error, reason} -> {:error, {:invalid_agent_projection, agent.id, reason}}
    end
  end

  defp derived_contract(lowering, operations) do
    %{
      "type" => "jidoka.agent.contract",
      "version" => 1,
      "id" => lowering.id,
      "schema" => lowering.document["schema"],
      "operations" => operations
    }
  end

  defp operations(routes) when is_list(routes), do: Authoring.traverse(routes, &operation/1)

  defp operations(_routes), do: Authoring.error("Stored Agent routes are invalid")

  defp operation(%{
         "signal_type" => signal_type,
         "action_id" => action_id,
         "defaults" => defaults,
         "priority" => priority
       }) do
    with {:ok, description} <- Library.describe(action_id) do
      {:ok,
       %{
         "kind" => "action",
         "signal_type" => signal_type,
         "action_id" => action_id,
         "name" => description["name"],
         "description" => description["description"],
         "input_schema" => description["input_schema"],
         "output_schema" => description["output_schema"],
         "state_requirements" => description["state_requirements"],
         "defaults" => defaults,
         "priority" => priority
       }}
    end
  end

  defp operation(_route), do: Authoring.error("Stored Agent route is invalid")

  defp runtime_state(pid) when is_pid(pid) do
    case Jido.AgentServer.agent(pid, 1_000) do
      %Jido.Agent{state: %{data: state}} when is_map(state) and not is_struct(state) -> state
      _other -> nil
    end
  catch
    :exit, _reason -> nil
  end

  defp runtime_state(_pid), do: nil

  defp lower_documents(documents) do
    Enum.reduce_while(documents, {:ok, []}, fn document, {:ok, lowerings} ->
      case Lowerer.lower(document) do
        {:ok, lowering} ->
          {:cont, {:ok, [lowering | lowerings]}}

        {:error, reason} ->
          {:halt, {:error, {:invalid_agent_document, document_id(document), reason}}}
      end
    end)
    |> case do
      {:ok, lowerings} -> {:ok, Enum.reverse(lowerings)}
      {:error, _reason} = error -> error
    end
  end

  defp unique_lowering_ids(lowerings) do
    duplicates =
      lowerings
      |> Enum.map(& &1.id)
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    if duplicates == [],
      do: :ok,
      else: {:error, {:duplicate_agent_ids, duplicates}}
  end

  defp document_id(document) when is_map(document), do: document["id"]
  defp document_id(_document), do: nil

  defp agent_status(_running?, _materialized?, error) when not is_nil(error),
    do: :unavailable

  defp agent_status(true, _materialized?, nil), do: :running
  defp agent_status(false, true, nil), do: :dormant
  defp agent_status(false, false, nil), do: :saved

  defp context(opts) do
    {
      Keyword.get(opts, :jido, Jidoka.Jido),
      Keyword.get(opts, :topology_id, Jidoka.Topology.topology().name)
    }
  end

  defp runtime_opts(opts), do: Keyword.take(opts, [:timeout, :context])

  defp public_status(status) do
    %{
      "status" => Atom.to_string(status.status),
      "ready" => status.status == :ready,
      "activation" => Atom.to_string(status.activation),
      "agents" => status.agents,
      "active_members" => status.active_members,
      "dormant_members" => status.dormant_members,
      "target_revision" => status.target_revision,
      "last_error" => member_error(status)
    }
  end

  defp member_error(%{restore_error: reason}) when not is_nil(reason),
    do: %{"code" => error_code(reason)}

  defp member_error(%{errors: errors}) when map_size(errors) > 0,
    do: %{"code" => "member_unavailable"}

  defp member_error(_status), do: nil

  defp member_error(nil, _id), do: nil

  defp member_error(%{restore_error: reason}, _id) when not is_nil(reason),
    do: %{"code" => error_code(reason)}

  defp member_error(%{errors: errors}, id) when is_map(errors) do
    case Map.fetch(errors, "agent/" <> id) do
      {:ok, reason} -> %{"code" => error_code(reason)}
      :error -> nil
    end
  end

  defp member_error(_status, _id), do: nil

  defp topology_error({:topology_unavailable, reason}),
    do: {:error, %{"code" => "topology_unavailable", "reason" => error_code(reason)}}

  defp topology_error(reason),
    do: {:error, %{"code" => "topology_unavailable", "reason" => error_code(reason)}}

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({code, _details}) when is_atom(code), do: Atom.to_string(code)
  defp error_code(_reason), do: "unavailable"
end

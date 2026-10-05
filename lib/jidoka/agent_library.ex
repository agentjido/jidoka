defmodule Jidoka.AgentLibrary do
  @moduledoc """
  Runs Jidoka Agent use cases against the root topology.

  The library owns no process. It writes desired `Jidoka.AgentSpec` records
  before it reconciles the Jido topology, calls members, and returns
  `Jidoka.AgentView` values to the public `Jidoka` facade. Jido remains the
  owner of live processes, accepted topology targets, and Agent checkpoints.
  """

  alias Jido.Agent.Authoring
  alias Jido.Topology.{Instance, Runtime}
  alias Jidoka.{AgentDefinition, AgentLoader, AgentSpec, AgentView, Capabilities, Repo}

  @doc false
  def create(attrs, opts \\ []) do
    {jido, topology_id} = context(opts)

    with {:ok, request} <- AgentDefinition.new(attrs),
         {:ok, _spec} <- request |> AgentSpec.create_changeset() |> Repo.insert(),
         :ok <-
           AgentLoader.load(
             jido: jido,
             topology_id: topology_id,
             timeout: Keyword.get(opts, :timeout, 60_000)
           ),
         {:ok, agent} <- get(request.id, opts) do
      {:ok, agent}
    end
  end

  @doc false
  def list(opts \\ []) do
    {jido, topology_id} = context(opts)

    with %Instance{} = target <- Runtime.target(jido, topology_id),
         status when is_map(status) <- Runtime.status(jido, topology_id),
         {:ok, agents} <-
           Authoring.traverse(
             target.definition.agents,
             &view(&1, jido, topology_id, status)
           ) do
      agents =
        agents
        |> Enum.filter(&(&1.source == :data_defined))
        |> Enum.sort_by(& &1.id)

      {:ok, agents}
    else
      {:error, reason} -> topology_error(reason)
      _other -> topology_error(:topology_unavailable)
    end
  end

  @doc false
  def get(id, opts \\ [])

  def get(id, opts) when is_binary(id) do
    {jido, topology_id} = context(opts)

    with {:ok, entry} <- entry(jido, topology_id, id),
         status when is_map(status) <- Runtime.status(jido, topology_id),
         {:ok, %AgentView{source: :data_defined} = agent} <-
           view(entry, jido, topology_id, status) do
      {:ok, agent}
    else
      {:ok, %AgentView{}} -> {:error, :agent_not_found}
      {:error, _reason} = error -> error
      _other -> topology_error(:topology_unavailable)
    end
  end

  def get(_id, _opts), do: {:error, :agent_not_found}

  @doc false
  def call(id, signal_type, input, opts \\ [])

  def call(id, signal_type, input, opts)
      when is_binary(id) and is_binary(signal_type) and is_map(input) do
    {jido, topology_id} = context(opts)

    with {:ok, entry} <- entry(jido, topology_id, id),
         {:ok, route} <- route(entry, signal_type) do
      dispatch(route, id, signal_type, input, opts, jido, topology_id)
    end
  end

  def call(_id, _signal_type, _input, _opts),
    do: Authoring.error("Agent call requires string identity, string signal type, and map input")

  @doc false
  def status(opts \\ []) do
    {jido, topology_id} = context(opts)

    case Runtime.status(jido, topology_id) do
      status when is_map(status) -> public_status(status)
      {:error, reason} -> topology_error(reason)
    end
  end

  defp entry(jido, topology_id, id) do
    with %Instance{} = target <- Runtime.target(jido, topology_id),
         %{} = entry <- Enum.find(target.definition.agents, &(&1.key == id)) do
      {:ok, entry}
    else
      nil -> {:error, :agent_not_found}
      {:error, reason} -> topology_error(reason)
      _other -> topology_error(:topology_unavailable)
    end
  end

  defp route(entry, signal_type) do
    routes = get_in(entry.definition.metadata, ["jidoka.capabilities", "routes"]) || []

    case Enum.find(routes, &(&1["signal_type"] == signal_type)) do
      nil -> {:error, :unknown_signal_type}
      route -> {:ok, route}
    end
  end

  defp dispatch(%{"kind" => "action"} = route, id, signal_type, input, opts, jido, topology_id) do
    with {:ok, input} <-
           Capabilities.normalize_action_input(
             route["action_id"],
             input,
             route["defaults"] || %{}
           ),
         {:ok, signal} <- Jido.Signal.new(signal_type, input, source: "/jidoka") do
      Runtime.call(jido, topology_id, id, signal, runtime_opts(opts))
    end
  end

  defp dispatch(%{"kind" => "ai"}, id, signal_type, input, opts, jido, topology_id) do
    timeout = Keyword.get(opts, :timeout, 120_000)

    with {:ok, query} <- ai_query(input),
         :ok <- Runtime.activate(jido, topology_id, id),
         :ok <- Runtime.await_ready(jido, topology_id, timeout),
         server when is_pid(server) <- Runtime.whereis_member(jido, topology_id, id) do
      request_opts =
        opts
        |> Keyword.take([:context])
        |> Keyword.merge(timeout: timeout, signal_type: signal_type, source: "/jidoka")

      Jido.AI.Request.send_and_await(server, query, request_opts)
    else
      nil -> {:error, :agent_unavailable}
      {:error, _reason} = error -> error
    end
  end

  defp dispatch(_route, _id, _signal_type, _input, _opts, _jido, _topology_id),
    do: Authoring.error("Agent route kind is invalid")

  defp ai_query(%{"query" => query} = input) when map_size(input) == 1 and is_binary(query),
    do: nonempty_query(query)

  defp ai_query(%{query: query} = input) when map_size(input) == 1 and is_binary(query),
    do: nonempty_query(query)

  defp ai_query(_input), do: Authoring.error("AI Agent input must contain one string query")

  defp nonempty_query(query) do
    if String.trim(query) == "",
      do: Authoring.error("AI Agent query must not be empty"),
      else: {:ok, query}
  end

  defp view(entry, jido, topology_id, status) do
    AgentView.project(entry,
      running?: is_pid(Runtime.whereis_member(jido, topology_id, entry.key)),
      topology_status: status
    )
  end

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

  defp topology_error({:topology_unavailable, reason}),
    do: {:error, %{"code" => "topology_unavailable", "reason" => error_code(reason)}}

  defp topology_error(reason),
    do: {:error, %{"code" => "topology_unavailable", "reason" => error_code(reason)}}

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({code, _details}) when is_atom(code), do: Atom.to_string(code)

  defp error_code(%{__struct__: module} = error) do
    if function_exported?(module, :exception, 1) do
      error
      |> Jido.Error.code()
      |> to_string()
    else
      "unavailable"
    end
  end

  defp error_code(_reason), do: "unavailable"
end

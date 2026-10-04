defmodule Jidoka.AgentLibrary do
  @moduledoc false

  alias Jido.Agent.Authoring
  alias Jido.Topology.{Instance, Runtime}
  alias Jidoka.{AgentDefinition, Capabilities}

  @doc false
  def create(attrs, opts \\ []) do
    {jido, topology_id} = context(opts)

    with {:ok, request} <- AgentDefinition.new(attrs),
         :ok <-
           Runtime.add_agent(jido, topology_id, request.id, request.definition,
             initial_state: request.initial_state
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
             &summary(&1, jido, topology_id, status)
           ) do
      agents = Enum.sort_by(agents, & &1["id"])

      {:ok, agents}
    else
      {:error, reason} -> topology_error(reason)
      _other -> topology_error(:topology_unavailable)
    end
  end

  @doc false
  def get(id, opts \\ [])

  def get(id, opts) when is_binary(id) do
    with {:ok, agents} <- list(opts),
         %{} = agent <- Enum.find(agents, &(&1["id"] == id)) do
      {:ok, agent}
    else
      nil -> {:error, :agent_not_found}
      {:error, _reason} = error -> error
    end
  end

  def get(_id, _opts), do: {:error, :agent_not_found}

  @doc false
  def call(id, signal_type, input, opts \\ [])

  def call(id, signal_type, input, opts)
      when is_binary(id) and is_binary(signal_type) and is_map(input) do
    {jido, topology_id} = context(opts)

    with {:ok, entry} <- entry(jido, topology_id, id),
         {:ok, route} <- route(entry, signal_type),
         {:ok, input} <-
           AgentDefinition.normalize_action_input(
             route["action_id"],
             input,
             route["defaults"] || %{}
           ),
         {:ok, signal} <- Jido.Signal.new(signal_type, input, source: "/jidoka") do
      Runtime.call(jido, topology_id, id, signal, runtime_opts(opts))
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

  defp summary(entry, jido, topology_id, status) do
    definition = entry.definition
    capability_data = definition.metadata["jidoka.capabilities"] || %{}
    schema_id = capability_data["schema_id"]

    with {:ok, schema} <- Capabilities.fetch(:schema, schema_id) do
      {:ok,
       %{
         "id" => entry.key,
         "name" => definition.metadata["display_name"] || definition.name,
         "description" => definition.description,
         "agent_type_id" => capability_data["agent_type_id"],
         "schema_id" => schema_id,
         "initial_state" => public_state(entry.initial_state, schema.state_keys),
         "metadata" => Map.delete(definition.metadata, "jidoka.capabilities"),
         "routes" => capability_data["routes"] || [],
         "status" =>
           if(is_pid(Runtime.whereis_member(jido, topology_id, entry.key)),
             do: "running",
             else: "dormant"
           ),
         "error" => member_error(status, entry.key)
       }}
    end
  end

  defp public_state(state, mapping) do
    reverse = Map.new(mapping, fn {public, trusted} -> {trusted, public} end)

    Map.new(state, fn {key, value} ->
      public_key = if is_atom(key), do: Map.get(reverse, key, Atom.to_string(key)), else: key
      {public_key, value}
    end)
  end

  defp context(opts) do
    {
      Keyword.get(opts, :jido, Jidoka.Jido),
      Keyword.get(opts, :topology_id, Jidoka.Topology.instance_id())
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
    do: public_error(reason)

  defp member_error(%{errors: errors}) when map_size(errors) > 0,
    do: %{"code" => "member_unavailable"}

  defp member_error(_status), do: nil

  defp member_error(%{restore_error: reason}, _key) when not is_nil(reason),
    do: public_error(reason)

  defp member_error(%{errors: errors}, key) do
    if Map.has_key?(errors, key), do: %{"code" => "member_unavailable"}
  end

  defp topology_error({:topology_unavailable, reason}),
    do: {:error, %{"code" => "topology_unavailable", "reason" => error_code(reason)}}

  defp topology_error(reason),
    do: {:error, %{"code" => "topology_unavailable", "reason" => error_code(reason)}}

  defp public_error(reason), do: %{"code" => error_code(reason)}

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

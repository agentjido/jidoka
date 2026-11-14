defmodule Jidoka.Capabilities.AgentSelection do
  @moduledoc "Resolves library references into one Agent's effective capabilities."

  alias Jido.Agent
  alias Jidoka.Capabilities.{Catalog, Library}

  @assignable_kinds [:action, :flow, :plugin, :skill]
  @metadata_key "jidoka_capabilities"

  @spec apply(Agent.definition(), [term()], Catalog.server()) ::
          {:ok, Agent.definition()} | {:error, term()}
  def apply(definition, references, server \\ Catalog)

  def apply(%Agent{} = definition, references, server) when is_list(references) do
    with {:ok, capabilities} <- expand(references, server, []),
         capabilities = unique(capabilities),
         {:ok, plugins} <- add_tools(definition.plugins, capabilities),
         {:ok, plugins} <- add_plugins(plugins, capabilities),
         {:ok, metadata} <- add_skills(definition.metadata, capabilities),
         do: Agent.define(%{Map.from_struct(definition) | plugins: plugins, metadata: metadata})
  end

  def apply(%Agent{}, references, _server),
    do: {:error, {:invalid_agent_capabilities, references}}

  defp expand(references, server, stack) do
    Enum.reduce_while(references, {:ok, []}, fn reference, {:ok, expanded} ->
      case expand_one(reference, server, stack) do
        {:ok, capabilities} -> {:cont, {:ok, expanded ++ capabilities}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp expand_one(reference, server, stack) do
    with {:ok, capability} <- Library.resolve(reference, server),
         {:ok, readiness} <- Catalog.readiness({capability.id, capability.vsn}, server),
         :ok <- available(capability, readiness) do
      key = {capability.id, capability.vsn}

      cond do
        capability.kind in @assignable_kinds ->
          {:ok, [capability]}

        capability.kind == :profile and key in stack ->
          {:error, {:capability_cycle, Enum.reverse([key | stack])}}

        capability.kind == :profile ->
          expand(capability.target.capabilities(), server, [key | stack])

        true ->
          {:error, {:capability_not_assignable_to_agent, key, capability.kind}}
      end
    end
  end

  defp available(_capability, %{"available" => true}), do: :ok

  defp available(capability, %{"available" => false, "reasons" => reasons}) do
    {:error, {:capability_unavailable, {capability.id, capability.vsn}, reasons}}
  end

  defp available(capability, _readiness),
    do: {:error, {:capability_unavailable, {capability.id, capability.vsn}, []}}

  defp unique(capabilities) do
    capabilities
    |> Enum.reduce({MapSet.new(), []}, fn capability, {seen, result} ->
      key = {capability.kind, capability.target}

      if MapSet.member?(seen, key),
        do: {seen, result},
        else: {MapSet.put(seen, key), [capability | result]}
    end)
    |> elem(1)
    |> Enum.reverse()
  end

  defp add_tools(plugins, capabilities) do
    tools =
      capabilities
      |> Enum.filter(&(&1.kind in [:action, :flow]))
      |> Enum.map(& &1.target)

    case {tools, Enum.find_index(plugins, &(&1.provider == Jido.AI.Agent.Plugin))} do
      {[], _index} ->
        {:ok, plugins}

      {_tools, nil} ->
        {:error, :agent_does_not_support_tools}

      {tools, index} ->
        contribution = Enum.at(plugins, index)
        current = Map.get(contribution.data, :tools, [])
        data = Map.put(contribution.data, :tools, Enum.uniq(current ++ tools))
        {:ok, List.replace_at(plugins, index, %{contribution | data: data})}
    end
  end

  defp add_plugins(plugins, capabilities) do
    capabilities
    |> Enum.filter(&(&1.kind == :plugin))
    |> Enum.reduce_while({:ok, plugins}, fn capability, {:ok, plugins} ->
      if Enum.any?(plugins, &(&1.provider == capability.target)) do
        {:cont, {:ok, plugins}}
      else
        case contribution(capability.target) do
          {:ok, contribution} -> {:cont, {:ok, plugins ++ [contribution]}}
          {:error, _reason} = error -> {:halt, error}
        end
      end
    end)
  end

  defp add_skills(metadata, capabilities) do
    selected =
      capabilities
      |> Enum.filter(&(&1.kind == :skill))
      |> Enum.map(fn capability ->
        %{
          "id" => capability.id,
          "vsn" => capability.vsn
        }
      end)

    case Map.get(metadata, @metadata_key, %{}) do
      %{"skills" => current} when is_list(current) ->
        capabilities = %{"skills" => unique_skill_references(current ++ selected)}
        {:ok, Map.put(metadata, @metadata_key, capabilities)}

      current when current == %{} ->
        if selected == [],
          do: {:ok, metadata},
          else: {:ok, Map.put(metadata, @metadata_key, %{"skills" => selected})}

      _other ->
        {:error, :invalid_agent_capability_metadata}
    end
  end

  defp unique_skill_references(skills) do
    Enum.uniq_by(skills, &{Map.get(&1, "id"), Map.get(&1, "vsn")})
  end

  defp contribution(provider) do
    case provider.lower(%{}, %{}) do
      {:ok, data} ->
        {:ok, %{id: provider.id(), provider: provider, vsn: provider.vsn(), data: data}}

      {:error, _reason} = error ->
        error

      other ->
        {:error, {:invalid_plugin_capability, provider, other}}
    end
  rescue
    error -> {:error, {:invalid_plugin_capability, provider, Exception.message(error)}}
  end
end

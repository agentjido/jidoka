defmodule Jidoka.Capabilities.AgentToolSources do
  @moduledoc "Builds trusted Jido AI tool sources from one Agent definition."

  alias Jido.Agent
  alias Jidoka.Capabilities.{Catalog, Codec, Skill, SkillSource}

  @metadata_key "jidoka_capabilities"

  @spec put(map(), map() | Agent.definition()) :: {:ok, map()} | {:error, term()}
  def put(context, agent) when is_map(context) and is_map(agent) do
    with {:ok, definition} <- definition(agent),
         {:ok, names} <- skill_names(definition.metadata),
         do: put_sources(context, names)
  end

  def put(_context, _agent), do: {:error, :invalid_agent_skill_context}

  defp definition(%Agent{} = definition), do: {:ok, definition}

  defp definition(%{stored: %{document: %{"definition" => document}}}) do
    Codec.decode_agent(document)
  end

  defp definition(%{stored: %{document: document}}) when is_map(document) do
    case Map.get(document, "definition") do
      definition when is_map(definition) -> Codec.decode_agent(definition)
      _other -> {:ok, %{metadata: %{}}}
    end
  end

  defp definition(_agent), do: {:ok, %{metadata: %{}}}

  defp skill_names(metadata) when is_map(metadata) do
    metadata
    |> Map.get(@metadata_key, %{})
    |> case do
      %{"skills" => skills} when is_list(skills) -> selected_names(skills)
      capabilities when capabilities == %{} -> {:ok, []}
      _other -> {:error, :invalid_agent_skill_metadata}
    end
  end

  defp skill_names(_metadata), do: {:error, :invalid_agent_skill_metadata}

  defp selected_names(skills) do
    if List.improper?(skills) do
      {:error, :invalid_agent_skill_metadata}
    else
      Enum.reduce_while(skills, {:ok, []}, fn reference, {:ok, names} ->
        case selected_name(reference) do
          {:ok, name} -> {:cont, {:ok, names ++ [name]}}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  defp selected_name(%{"id" => id, "vsn" => vsn} = reference)
       when map_size(reference) == 2 and is_binary(id) and is_integer(vsn) and vsn > 0 do
    case Catalog.fetch({id, vsn}) do
      {:ok, {:skill, %Skill{name: name}}} -> {:ok, name}
      _other -> {:error, :invalid_agent_skill_metadata}
    end
  end

  defp selected_name(_reference), do: {:error, :invalid_agent_skill_metadata}

  defp put_sources(context, []), do: {:ok, context}

  defp put_sources(context, names) do
    source = {SkillSource, %{names: Enum.uniq(names)}}

    case Map.get(context, :jido_ai_tool_sources, []) do
      sources when is_list(sources) ->
        if List.improper?(sources),
          do: {:error, :invalid_agent_skill_context},
          else: {:ok, Map.put(context, :jido_ai_tool_sources, Enum.uniq(sources ++ [source]))}

      _other ->
        {:error, :invalid_agent_skill_context}
    end
  end
end

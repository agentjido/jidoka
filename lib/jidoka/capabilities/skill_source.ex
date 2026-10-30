defmodule Jidoka.Capabilities.SkillSource do
  @moduledoc "Exposes only an Agent's selected Jido AI Skills."

  @behaviour Jido.AI.ToolSource

  alias Jidoka.Capabilities.Skill

  @tool_name "load_skill"

  @impl Jido.AI.ToolSource
  def list_tools(config, _context) do
    with {:ok, names} <- names(config),
         {:ok, available} <- Jido.AI.Skill.discover([Skill.root()]),
         {:ok, selected} <- select(available, names) do
      if selected == [], do: {:ok, []}, else: {:ok, [tool_definition(selected)]}
    end
  end

  @impl Jido.AI.ToolSource
  def run_tool(%{name: @tool_name, arguments: arguments}, config, _context) do
    with {:ok, names} <- names(config),
         {:ok, name} <- requested_name(arguments),
         true <- name in names do
      Jido.AI.Skill.load([Skill.root()], name)
    else
      false -> {:error, :skill_not_selected}
      {:error, _reason} = error -> error
    end
  end

  def run_tool(%{name: name}, _config, _context), do: {:error, {:unknown_skill_tool, name}}
  def run_tool(_call, _config, _context), do: {:error, :invalid_skill_tool_call}

  defp names(config) when is_map(config) do
    case Map.get(config, :names, Map.get(config, "names")) do
      names when is_list(names) -> validate_names(names)
      _other -> {:error, :invalid_skill_source}
    end
  end

  defp names(_config), do: {:error, :invalid_skill_source}

  defp validate_names(names) do
    if not List.improper?(names) and Enum.all?(names, &(is_binary(&1) and &1 != "")),
      do: {:ok, Enum.uniq(names)},
      else: {:error, :invalid_skill_source}
  end

  defp select(available, names) do
    available_by_name = Map.new(available, &{&1.name, &1})

    case Enum.find(names, &(not Map.has_key?(available_by_name, &1))) do
      nil -> {:ok, Enum.map(names, &Map.fetch!(available_by_name, &1))}
      name -> {:error, {:unknown_skill, name}}
    end
  end

  defp requested_name(arguments) when is_map(arguments) do
    case Map.get(arguments, :name, Map.get(arguments, "name")) do
      name when is_binary(name) and name != "" -> {:ok, name}
      _other -> {:error, :invalid_skill_name}
    end
  end

  defp requested_name(_arguments), do: {:error, :invalid_skill_name}

  defp tool_definition(skills) do
    catalog = Enum.map_join(skills, "\n", &"- #{&1.name}: #{one_line(&1.description)}")

    %{
      name: @tool_name,
      description: """
      Load the instructions for one selected skill. Use a skill when its description matches the task.

      Selected skills:
      #{catalog}
      """,
      parameter_schema: [
        name: [type: :string, required: true, doc: "The exact selected skill name"]
      ]
    }
  end

  defp one_line(description), do: description |> String.replace(~r/\s+/u, " ") |> String.trim()
end

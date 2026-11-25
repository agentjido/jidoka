defmodule Jidoka.Runtime.OperatorSkills do
  @moduledoc false
  @behaviour Jido.AI.ToolSource

  alias Jido.AI.Skill

  @skill "build-agent"

  @impl true
  def list_tools(_config, _context) do
    with {:ok, %{description: description}} <- load_skill(@skill) do
      {:ok,
       [
         %{
           name: "load_skill",
           description: "Load #{@skill}. #{description}",
           parameter_schema: [name: [type: :string, required: true, doc: "Use #{@skill}."]]
         }
       ]}
    end
  end

  @impl true
  def run_tool(%{name: "load_skill", arguments: arguments}, _config, _context) do
    load_skill(Map.get(arguments, "name", arguments[:name]))
  end

  defp load_skill(@skill),
    do: Skill.load([Application.app_dir(:jidoka, "priv/skills")], @skill)

  defp load_skill(name), do: {:error, {:unknown_skill, name}}
end

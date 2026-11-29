defmodule Jidoka.Runtime.OperatorSkills do
  @moduledoc false
  @behaviour Jido.AI.ToolSource

  alias Jido.AI.Skill

  @skills ~w(build-agent improve-agent)

  @impl true
  def list_tools(_config, _context) do
    {:ok,
     [
       %{
         name: "load_skill",
         description: "Load the instructions to draft or improve an Agent.",
         parameter_schema: [
           name: [type: :string, required: true, doc: "Use build-agent or improve-agent."]
         ]
       }
     ]}
  end

  @impl true
  def run_tool(%{name: "load_skill", arguments: arguments}, _config, _context) do
    load_skill(Map.get(arguments, "name", arguments[:name]))
  end

  defp load_skill(name) when name in @skills,
    do: Skill.load([Application.app_dir(:jidoka, "priv/skills")], name)

  defp load_skill(name), do: {:error, {:unknown_skill, name}}
end

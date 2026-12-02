defmodule Jidoka.Runtime.OperatorSkills do
  @moduledoc false
  @behaviour Jido.AI.ToolSource

  alias Jido.AI.Skill

  @skills [
    %{name: "build-agent", description: "Draft a new Jido Agent"},
    %{name: "improve-agent", description: "Inspect an Agent, fix a test, or change its schedule"}
  ]
  @skill_names Enum.map(@skills, & &1.name)

  def catalog, do: @skills

  def chat_instructions do
    shortcuts = Enum.map_join(@skill_names, ", ", &("$" <> &1))

    "In the owner's current message, treat an explicit #{shortcuts} request as a skill " <>
      "selection. Call load_skill with its name, without the dollar sign, before doing the work."
  end

  @impl true
  def list_tools(_config, _context) do
    {:ok,
     [
       %{
         name: "load_skill",
         description:
           "Load the instructions to draft an Agent, or to inspect, repair, or schedule one.",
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

  defp load_skill(name) when name in @skill_names,
    do: Skill.load([Application.app_dir(:jidoka, "priv/skills")], name)

  defp load_skill(name), do: {:error, {:unknown_skill, name}}
end

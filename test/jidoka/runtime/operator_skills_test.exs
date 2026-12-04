defmodule Jidoka.Runtime.OperatorSkillsTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Runtime
  alias Jidoka.Runtime.OperatorSkills

  test "advertises the bundled Agent instructions and loads only their catalog names" do
    assert {:ok, [%{name: "load_skill", parameter_schema: [name: _]}]} =
             OperatorSkills.list_tools(%{}, %{})

    assert [%{name: "build-agent"}, %{name: "improve-agent"}] =
             catalog = Runtime.operator_skills()

    for %{name: name} <- catalog do
      assert OperatorSkills.chat_instructions() =~ "$" <> name

      assert {:ok, %{name: ^name, instructions: instructions}} =
               OperatorSkills.run_tool(
                 %{name: "load_skill", arguments: %{"name" => name}},
                 %{},
                 %{}
               )

      assert instructions =~ "Agent"
    end

    assert {:error, {:unknown_skill, "web-browsing"}} =
             OperatorSkills.run_tool(
               %{name: "load_skill", arguments: %{name: "web-browsing"}},
               %{},
               %{}
             )
  end
end

defmodule Jidoka.OperatorPromptTest do
  use Jidoka.StorageCase, async: false

  @sources ~w(lib/jidoka/agents/operator/agent.ex priv/skills/build-agent/SKILL.md
              priv/skills/improve-agent/SKILL.md)
  @operation ~r/\b(?:agents|catalog|chat|system)\.[a-z_]+(?:\.[a-z_]+)*\b/

  test "the Operator prompt and skills name only registered Link operations" do
    for source <- @sources do
      ids = @operation |> Regex.scan(File.read!(source)) |> List.flatten() |> Enum.uniq()
      assert ids != []

      for id <- ids do
        refute match?(
                 {:error, reason}
                 when reason in [:unknown_operation, %{"code" => "unknown_operation"}],
                 JidokaLink.operator_call(nil, id, %{})
               ),
               "#{source} names #{id}, which is not a Link operation"
      end
    end
  end
end

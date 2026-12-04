Code.require_file("unit_mocks_test.exs", __DIR__)

defmodule JidokaAdmin.OperationsTest do
  use ExUnit.Case, async: true

  import Mimic

  alias Jidoka.{Agents, Chat, Realm, Runtime}
  alias JidokaAdmin.Operations

  @moduletag :unit

  setup :verify_on_exit!

  test "compares saved revisions and uses the current default Realm access" do
    older = %{
      name: "Operator",
      model: %{"model" => "provider:model", "options" => %{"reasoning_effort" => "medium"}},
      capabilities: [%{"kind" => "action", "id" => "search", "vsn" => 1}],
      plugins: [%{"id" => "browser", "vsn" => 1}],
      realm_plugins: []
    }

    newer = %{
      older
      | capabilities: [%{"kind" => "action", "id" => "search", "vsn" => 2}],
        realm_plugins: [
          %{name: "Workspace", profile: "files", plugin: "jidoka/agents/operator/workspace"},
          %{name: "Archive", profile: "archive", plugin: "fixture/archive"}
        ]
    }

    stub(Agents, :inspection_revision, fn
      "operator", 1 -> {:ok, older}
      "operator", 2 -> {:ok, newer}
      "operator", 3 -> {:error, :revision_not_found}
    end)

    realm = %{id: "default", profile_id: "files"}
    profile = %{id: "files"}
    expect(Realm, :get, fn "default" -> {:ok, realm} end)
    expect(Realm, :get_profile, fn "files" -> {:ok, profile} end)
    expect(Realm, :inspection, fn ^realm, ^profile -> {:ok, %{access: :read_only}} end)

    assert Operations.comparison("operator", 1, 2) ==
             {:ok,
              [
                ["Name", "Operator", "Operator", "Same"],
                ["Model", "provider:model", "provider:model", "Same"],
                ["Reasoning effort", "medium", "medium", "Same"],
                ["Capabilities", "action · search@1", "action · search@2", "Changed"],
                ["Declared plugins", "browser@1", "browser@1", "Same"],
                [
                  "Realm bindings",
                  "None",
                  "Workspace (files) · current default Realm access read_only, Archive (archive) · access supplied at admission",
                  "Changed"
                ]
              ]}

    expect(Realm, :get, fn "default" -> {:error, :realm_not_found} end)
    assert {:ok, rows} = Operations.comparison("operator", 1, 2)
    assert ["Realm bindings", "None", description, "Changed"] = List.last(rows)
    assert description =~ "current default Realm access unavailable"
    assert Operations.comparison("operator", 1, 3) == {:error, :revision_not_found}
  end

  test "samples the first 20 distinct successful Sessions and returns a query error" do
    candidates =
      for index <- 1..22 do
        %{
          id: "turn-#{index}",
          status: "done",
          failure: nil,
          agent_id: "agent",
          session_id: "session-#{index}"
        }
      end

    first = hd(candidates)

    expect(Chat, :inspect_reply_work, fn :recent ->
      {:ok,
       [
         %{first | failure: "failed", session_id: "failed"},
         %{first | status: "prepared", session_id: "prepared"},
         %{first | session_id: nil},
         first
         | candidates
       ]}
    end)

    expect(Runtime, :session_trace, 20, fn "agent", "session-" <> id ->
      if String.to_integer(id) <= 20,
        do: {:ok, %{id: id}},
        else: flunk("sampled an older Session")
    end)

    assert {:ok, results} = Operations.checkpoint_sample()

    assert Enum.map(results, fn {work, {:ok, session}} -> {work.id, session.id} end) ==
             Enum.map(1..20, &{"turn-#{&1}", to_string(&1)})

    expect(Chat, :inspect_reply_work, fn :recent -> {:error, :database_unavailable} end)
    assert Operations.checkpoint_sample() == {:error, :database_unavailable}
  end
end

defmodule JidokaTest.Integration.ACP do
  @moduledoc false

  import ExUnit.Assertions, only: [assert: 1]

  alias Jidoka.StorageCase
  alias JidokaTest.DefinitionFixtures
  alias JidokaTest.Integration.Inference
  alias JidokaTest.LinkWebSocketFixture

  def start!(tags) do
    {:ok, _inference} = Inference.setup(Map.put(tags, :fixture_only, true))
    StorageCase.start_chat_runtime!()
    owner = StorageCase.create_test_owner!()
    scope = JidokaLink.authentication({:scope, owner})
    agent_id = "managed-acp-fixture"

    document =
      DefinitionFixtures.document(agent_id, "ACP Fixture", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })

    assert {:ok, _revision} = JidokaLink.agents({:create_document, document})

    input = %{
      "label" => "ACP client",
      "transport" => "link",
      "grants" => Map.new(~w(chat.start chat.prompt chat.turn), &{&1, [agent_id]})
    }

    assert {:ok, credential} = JidokaLink.authentication({:issue_link_credential, scope, input})
    {:websocket, url, token} = LinkWebSocketFixture.start!(credential.token)

    %{url: url, token: token, agent_id: agent_id}
  end
end

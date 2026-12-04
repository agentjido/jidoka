defmodule JidokaTest.DefinitionFixtures do
  @moduledoc false

  def document(id, name, template \\ nil, fields \\ %{}) do
    fields = Map.merge(fields, %{"id" => id, "name" => name, "template" => template})
    {:ok, preview} = Jidoka.preview_agent_definition({:new, fields})
    preview.document
  end

  def connected_chat_fields(id) do
    ref = %{"id" => "jido.ai/agent", "vsn" => 1}
    chat = %{"id" => "jido.chat", "vsn" => 1}
    connect = %{"id" => "connect/fixture/fixture.item.get", "vsn" => 1}

    client =
      tagged_map(%{
        "adapter" => tagged_atom("fixture/chat-adapter"),
        "id" => "local"
      })

    connection =
      tagged_map(%{
        "name" => tagged_atom("fixture/chat-connection"),
        "client" => client,
        "commands" => [tagged_atom("jido.chat/commands/send-message")],
        "rooms" => ["room-1"]
      })

    %{
      "id" => id,
      "prompt" => "Summarize the notes.",
      "model" => "openai:gpt-5-mini",
      "capabilities" => [connect],
      "plugins" => [
        %{
          "ref" => ref,
          "config" => %{
            "reasoning" => %{"id" => "jido.ai/reasoning/react", "vsn" => 1},
            "config" => %{},
            "tools" => []
          }
        },
        %{"ref" => chat, "config" => tagged_map(%{"connections" => [connection]})}
      ]
    }
  end

  defp tagged_map(fields) do
    %{
      "$type" => "map",
      "entries" =>
        Enum.map(fields, fn {key, value} ->
          %{"key" => tagged_atom("jidoka/keys/" <> key), "value" => value}
        end)
    }
  end

  defp tagged_atom(id), do: %{"$type" => "atom", "id" => id, "vsn" => 1}
end

defmodule Jidoka.Chat.InteractionTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.{Content, Message}
  alias Jidoka.Chat.{Domain, Interaction, RoomMessage}

  @room "review"
  @recipient "human:owner"
  @card %{"kind" => "decision", "title" => "Weekly review", "body" => "Choose a format."}
  @decision Map.put(@card, "options", ["Short summary", "Detailed list"])

  test "keeps Agent prose and assigns stable option IDs" do
    text = "The report is ready."
    parts = Interaction.content(text <> "\n" <> fenced(@decision), @recipient)

    assert [%Content{kind: :text, text: ^text}, %Content{kind: :card}] = parts
    card = Interaction.card(message(:agent, parts))

    assert Interaction.describe(card) == %{
             "kind" => "decision",
             "title" => "Weekly review",
             "body" => "Choose a format.",
             "rows" => [],
             "options" => [
               %{"id" => "1", "label" => "Short summary"},
               %{"id" => "2", "label" => "Detailed list"}
             ],
             "recipient" => @recipient
           }

    assert Interaction.card(message(:human, parts)) == nil
  end

  test "accepts a summary with a row and up to one action" do
    for options <- [[], ["Show items"]] do
      summary = %{
        "kind" => "summary",
        "title" => "Weekly work",
        "body" => "Two open items.",
        "rows" => [%{"label" => "Open", "value" => "2"}],
        "options" => options
      }

      assert [%Content{card: card}] = Interaction.content(fenced(summary), @recipient)
      view = Interaction.describe(card)

      assert view["rows"] == [%{"label" => "Open", "value" => "2"}]
      assert Enum.map(view["options"], & &1["label"]) == options
    end
  end

  test "keeps invalid blocks as plain text" do
    for data <- [
          @card,
          %{@decision | "options" => ["Repeat", "Repeat"]},
          %{@decision | "options" => ["", "Continue"]},
          %{@decision | "title" => "Invalid\nheading"},
          %{@decision | "body" => String.duplicate("x", 501)},
          %{@decision | "kind" => "unknown"},
          Map.put(@decision, "rows", [%{"label" => "Missing value"}]),
          Map.put(@decision, "rows", "invalid"),
          Map.put(@decision, "rows", List.duplicate(%{"label" => "Open", "value" => "2"}, 7))
        ] do
      text = fenced(data)
      assert [%Content{kind: :text, text: ^text}] = Interaction.content(text, @recipient)
    end

    for text <- ["```jidoka-card\n{invalid\n```", fenced(@decision) <> "\nOther text"] do
      assert [%Content{kind: :text, text: ^text}] = Interaction.content(text, @recipient)
    end
  end

  test "presents the selected response and hides the recipient key" do
    assert [%Content{card: card}] = Interaction.content(fenced(@decision), @recipient)
    root = %{id: "question", interaction: Interaction.describe(card)}
    response_id = Interaction.response_id(@room, @recipient, root.id)
    reply = %{id: "unrelated", text: "Other message"}

    expect(Ash, :read, 2, fn %Ash.Query{resource: RoomMessage}, opts ->
      assert opts == [domain: Domain, authorize?: false]
      {:ok, [%RoomMessage{id: response_id, payload: %{"metadata" => %{"card_choice" => "2"}}}]}
    end)

    assert {:ok, %{root: %{interaction: view}, messages: [^reply]}} =
             Interaction.present(%{root: root, messages: [reply]}, @room, @recipient)

    assert %{"selected" => "2", "can_respond" => true} = view
    refute Map.has_key?(view, "recipient")

    assert {:ok, %{interaction: %{"selected" => "2", "can_respond" => false}}} =
             Interaction.present(root, @room, "human:other")
  end

  defp message(kind, parts) do
    Message.new(%{
      id: "post-1",
      room_id: @room,
      actor: %{kind: kind, id: "author"},
      content: parts
    })
  end

  defp fenced(data), do: "```jidoka-card\n#{Jason.encode!(data)}\n```"
end

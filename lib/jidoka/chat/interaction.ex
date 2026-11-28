defmodule Jidoka.Chat.Interaction do
  @moduledoc false

  require Ash.Query

  alias Jido.Chat.{Card, Content, Message}
  alias Jidoka.Chat.{Domain, RoomMessage}

  @block ~r/^(?<text>.*?)(?:\A|\r?\n)```jidoka-card[ \t]*\r?\n(?<json>.*?)\r?\n```\s*\z/s

  @doc "Returns the instructions for interaction cards."
  def instructions do
    """
    Use ordinary Markdown for normal replies. When a compact status summary or a choice would help,
    you may end your reply with one fenced `jidoka-card` block containing only a JSON object.
    Use {"kind":"summary","title":"Weekly work","body":"Two items are open.","rows":[{"label":"Open","value":"2"}],"options":["Show open items"]}
    or {"kind":"decision","title":"Weekly review","body":"Which format should I prepare?","options":["Short summary","Detailed list"]}.
    Use a short title and plain text in the card. A summary can have up to six rows and one optional
    follow-up button. A decision has two to four distinct options. A button sends the user's choice
    to you in this conversation. Use buttons for chat follow-ups, never for permissions or tool access.
    """
  end

  @doc "Extracts a valid interaction card from an Agent reply and preserves its text."
  def content(text, recipient) do
    with %{"text" => prose, "json" => json} when byte_size(json) <= 4_096 <-
           Regex.named_captures(@block, text),
         {:ok, data} <- Jason.decode(json),
         {:ok, card} <- build_card(data, recipient) do
      case String.trim_trailing(prose) do
        "" -> [Content.card(card)]
        prose -> [Content.text(prose), Content.card(card)]
      end
    else
      _invalid -> [Content.text(text)]
    end
  end

  @doc "Reads the interaction card in a message."
  def card(%Message{actor: %{kind: :agent}, content: content}) do
    Enum.find_value(content, fn
      %Content{card: %Card{metadata: %{"jidoka_kind" => kind}} = card}
      when kind in ["summary", "decision"] ->
        card

      _part ->
        nil
    end)
  end

  def card(%Message{}), do: nil

  @doc "Describes an interaction for the chat interface."
  def describe(%Card{} = card) do
    %{
      "kind" => card.metadata["jidoka_kind"],
      "title" => card.title,
      "body" => card.summary,
      "rows" =>
        for(
          field <- card.components,
          field.kind == :field,
          do: %{"label" => field.label, "value" => field.text}
        ),
      "options" =>
        for(
          button <- card.components,
          button.kind == :button,
          do: %{"id" => button.id, "label" => button.label}
        ),
      "recipient" => card.metadata["recipient"]
    }
  end

  @doc "Derives the message ID for an interaction response."
  def response_id(room_id, recipient, message_id) do
    digest = :crypto.hash(:sha256, :erlang.term_to_binary({room_id, recipient, message_id}))
    "msg_card_" <> Base.url_encode64(digest, padding: false)
  end

  @doc "Builds the interaction data shown to the reader."
  def present(%{messages: messages} = page, room_id, viewer) do
    root = Map.get(page, :root)

    with {:ok, responses} <- responses([root | messages], room_id) do
      page = %{
        page
        | messages: Enum.map(messages, &present_message(&1, room_id, viewer, responses))
      }

      {:ok,
       if(root, do: %{page | root: present_message(root, room_id, viewer, responses)}, else: page)}
    end
  end

  def present(%{interaction: _card} = message, room_id, viewer) do
    with {:ok, responses} <- responses([message], room_id) do
      {:ok, present_message(message, room_id, viewer, responses)}
    end
  end

  def present(result, _room_id, _viewer), do: {:ok, result}

  defp responses(messages, room_id) do
    ids =
      for %{id: id, interaction: %{"recipient" => recipient, "options" => [_ | _]}} <- messages,
          is_binary(recipient),
          do: response_id(room_id, recipient, id)

    case ids do
      [] ->
        {:ok, %{}}

      ids ->
        RoomMessage
        |> Ash.Query.filter(room_id == ^room_id and id in ^ids)
        |> Ash.read(domain: Domain, authorize?: false)
        |> case do
          {:ok, records} ->
            {:ok, Map.new(records, &{&1.id, get_in(&1.payload, ["metadata", "card_choice"])})}

          {:error, _reason} ->
            {:error, :chat_storage_error}
        end
    end
  end

  defp present_message(%{id: id, interaction: card} = message, room_id, viewer, responses) do
    {recipient, card} = Map.pop(card, "recipient")
    selected = Map.get(responses, response_id(room_id, recipient, id))

    %{
      message
      | interaction:
          Map.merge(card, %{"selected" => selected, "can_respond" => viewer == recipient})
    }
  end

  defp present_message(message, _room_id, _viewer, _responses), do: message

  defp build_card(%{"kind" => kind, "title" => title, "body" => body} = data, recipient)
       when kind in ["summary", "decision"] do
    rows = Map.get(data, "rows", [])
    options = Map.get(data, "options", [])

    if line?(title, 100) and line?(body, 500) and rows?(rows) and options?(kind, options) do
      fields = Enum.map(rows, &Card.field(&1["label"], &1["value"]))

      buttons =
        options
        |> Enum.with_index(1)
        |> Enum.map(fn {label, id} -> Card.button(label, Integer.to_string(id)) end)

      {:ok,
       Card.new(%{
         title: title,
         summary: body,
         components: fields ++ buttons,
         metadata: %{"jidoka_kind" => kind, "recipient" => recipient}
       })}
    else
      :error
    end
  end

  defp build_card(_data, _recipient), do: :error

  defp rows?(rows) when is_list(rows) and length(rows) <= 6 do
    Enum.all?(rows, fn
      %{"label" => label, "value" => value} -> line?(label, 80) and line?(value, 160)
      _other -> false
    end)
  end

  defp rows?(_rows), do: false

  defp options?("summary", []), do: true
  defp options?("summary", [label]), do: line?(label, 80)

  defp options?("decision", labels) when is_list(labels) and length(labels) in 2..4,
    do: Enum.all?(labels, &line?(&1, 80)) and Enum.uniq(labels) == labels

  defp options?(_kind, _options), do: false

  defp line?(value, max) when is_binary(value) and byte_size(value) <= max,
    do:
      value != "" and String.trim(value) == value and not Regex.match?(~r/[\x00-\x1f\x7f]/, value)

  defp line?(_value, _max), do: false
end

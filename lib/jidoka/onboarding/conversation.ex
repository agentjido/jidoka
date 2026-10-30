defmodule Jidoka.Onboarding.Conversation do
  @moduledoc "Creates the durable onboarding chat and hands it to the default Agent."

  alias Jido.Chat.{Actor, Content, Message}
  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.Snapshot

  @room_id "room_onboarding"
  @agent_id "jido"
  @event_metadata %{"onboarding" => %{"event" => "agent_joined"}}

  @spec handoff(User.t(), Snapshot.t(), keyword()) ::
          {:ok, %{room: map(), messages: [Message.t()], reply: Message.t()}} | {:error, term()}
  def handoff(owner, snapshot, opts \\ [])

  def handoff(%User{} = owner, %Snapshot{connection: %{model: model}} = snapshot, opts) do
    chat_opts = Keyword.take(opts, [:jido, :timeout])

    with {:ok, room} <-
           Jidoka.Chat.create_room(
             owner,
             [@agent_id],
             %{
               id: @room_id,
               title: "Welcome to Jidoka",
               metadata: %{
                 "purpose" => "onboarding",
                 "selected_model" => model
               }
             },
             Keyword.take(chat_opts, [:jido])
           ),
         :ok <- append_guide_history(owner, room.id, snapshot),
         {:ok, messages} <- Jidoka.Chat.list_messages(owner, room.id),
         {:ok, reply} <- agent_reply(owner, room, snapshot, messages, chat_opts),
         {:ok, messages} <- Jidoka.Chat.list_messages(owner, room.id) do
      {:ok, %{room: room, messages: messages, reply: reply}}
    end
  end

  def handoff(_owner, _snapshot, _opts), do: {:error, :invalid_onboarding_handoff}

  @spec room_id() :: String.t()
  def room_id, do: @room_id

  defp append_guide_history(owner, room_id, snapshot) do
    [
      message(
        "onboarding_guide_started",
        room_id,
        Actor.new(%{id: "setup-guide", kind: :system, display_name: "Setup guide"}),
        :system,
        "I checked this system for a model connection for #{snapshot.agent_name}."
      ),
      message(
        "onboarding_model_selected",
        room_id,
        Actor.new(%{id: owner.id, kind: :human, display_name: "You"}),
        :user,
        "Use #{snapshot.connection.model}."
      )
    ]
    |> Enum.reduce_while(:ok, fn message, :ok ->
      case Jidoka.Chat.Storage.append_message(Jidoka.Chat.Domain, message) do
        {:ok, _message} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp agent_reply(owner, room, snapshot, messages, opts) do
    case Enum.find(messages, &agent_joined?/1) do
      %Message{} = reply ->
        {:ok, reply}

      nil ->
        prompt =
          "You are #{snapshot.agent_name}, the default Jido Agent. " <>
            "You joined the onboarding chat after the owner selected #{snapshot.connection.model}. " <>
            "In one short message, introduce yourself, confirm that your model connection works, " <>
            "and ask what the owner wants help with first."

        Jidoka.Chat.prompt_agent(
          owner,
          room.id,
          @agent_id,
          prompt,
          Keyword.merge(opts, reply_metadata: @event_metadata)
        )
    end
  end

  defp agent_joined?(%Message{metadata: metadata}),
    do: get_in(metadata, ["onboarding", "event"]) == "agent_joined"

  defp message(id, room_id, actor, role, text) do
    Message.new(%{
      id: id,
      room_id: room_id,
      actor: actor,
      role: role,
      content: [Content.text(text)],
      metadata: %{"onboarding" => %{"backfilled" => true}}
    })
  end
end

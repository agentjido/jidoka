defmodule Jidoka.Onboarding.Conversation do
  @moduledoc "Creates the durable onboarding chat and hands it to the default Agent."

  alias Jido.Chat.Message
  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.{ConversationScript, Snapshot}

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
    Jidoka.Chat.append_messages(
      owner,
      room_id,
      ConversationScript.messages(room_id, owner, snapshot)
    )
  end

  defp agent_reply(owner, room, snapshot, messages, opts) do
    case Enum.find(messages, &agent_joined?/1) do
      %Message{} = reply ->
        {:ok, reply}

      nil ->
        Jidoka.Chat.prompt_agent(
          owner,
          room.id,
          @agent_id,
          ConversationScript.agent_prompt(snapshot),
          Keyword.merge(opts, reply_metadata: @event_metadata)
        )
    end
  end

  defp agent_joined?(%Message{metadata: metadata}),
    do: get_in(metadata, ["onboarding", "event"]) == "agent_joined"
end

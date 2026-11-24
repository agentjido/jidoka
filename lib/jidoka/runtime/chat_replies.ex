defmodule Jidoka.Runtime.ChatReplies do
  @moduledoc false

  use GenServer

  alias Jido.{Session, Signal}
  alias Jidoka.{Chat, Runtime}

  @max_entries 64
  @max_session_bytes 64_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    send(self(), :poll)
    {:ok, nil}
  end

  @impl true
  def handle_info(:poll, state) do
    delay = if process_next() == :processed, do: 25, else: 1_000
    Process.send_after(self(), :poll, delay)
    {:noreply, state}
  end

  def process_next do
    with {:ok, %{id: id, agent_id: agent_id}} <- Chat.reply_work(:next) do
      :global.trans({{__MODULE__, agent_id}, self()}, fn ->
        case Chat.reply_work({:get, id}) do
          {:ok, %{status: status} = work} when status != :done ->
            case process_work(work) do
              {:ok, _work} ->
                :processed

              {:error, _reason} ->
                with {:ok, %{status: status} = current} when status != :done <-
                       Chat.reply_work({:get, work.id}) do
                  Chat.reply_work({:defer, current})
                end

                :retry
            end

          _other ->
            :idle
        end
      end)
    else
      _other -> :idle
    end
  end

  defp process_work(%{status: :published} = work) do
    with :ok <- acknowledge(work), do: Chat.reply_work({:complete, work})
  end

  defp process_work(%{status: :pending} = work) do
    with {:ok, false} <- Chat.reply_work({:earlier?, work}),
         {:ok, _room} <- Chat.get_room({:agent, work.agent_id}, work.room_id),
         {:ok, previous} <- Chat.reply_work({:previous, work}),
         {:ok, session_id, previous_id} <- choose_session(work, previous),
         {:ok, prepared} <- Chat.reply_work({:prepare, work.id, session_id, previous_id}) do
      process_work(prepared)
    else
      {:ok, true} ->
        {:error, :earlier_reply_pending}

      {:error, :room_not_found} ->
        Chat.reply_work({:publish, work, {:error, :membership_removed}})

      {:error, _reason} = error ->
        error
    end
  end

  defp process_work(%{status: :prepared} = work) do
    with {:ok, _room} <- Chat.get_room({:agent, work.agent_id}, work.room_id),
         {:ok, session} <- load_session(work),
         signal =
           Signal.new!(
             "jido.ai.request",
             %{input: request_text(work.context["packet"]), stream: false},
             source: "/jidoka/chat",
             id: work.id
           ),
         {:ok, %{reply: %Signal{data: data}}} <-
           Runtime.run_chat_turn(work.agent_id, session, signal),
         {:ok, text} <- reply_text(data) do
      Chat.reply_work({:publish, work, {:ok, text}})
    else
      {:error, :turn_cancelled} ->
        Chat.reply_work({:cancel, work})

      {:error, :room_not_found} ->
        Chat.reply_work({:publish, work, {:error, :membership_removed}})

      {:error, reason}
      when reason in [
             :agent_not_found,
             :agent_definition_not_found,
             :chat_turn_failed,
             :invalid_session_result,
             :empty_chat_reply
           ] ->
        Chat.reply_work({:publish, work, {:error, reason}})

      {:error, _reason} = error ->
        error
    end
  end

  defp acknowledge(%{session_id: nil}), do: :ok

  defp acknowledge(work), do: Runtime.acknowledge_chat_turn(work.agent_id, work.id)

  defp choose_session(work, nil), do: {:ok, session_id(work), nil}

  defp choose_session(work, %{session_id: id}) do
    case Runtime.get_session(id) do
      {:ok, %Session{status: :closed}} ->
        {:ok, session_id(work), id}

      {:ok, %Session{} = session} ->
        if session.thread.rev < @max_entries and
             :erlang.external_size(Session.encode(session)) < @max_session_bytes do
          {:ok, id, nil}
        else
          with :ok <- Runtime.close_chat_session(work.agent_id, session) do
            {:ok, session_id(work), id}
          end
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp load_session(work) do
    case Runtime.get_session(work.session_id) do
      {:ok, %Session{} = session} ->
        {:ok, session}

      {:error, :session_not_found} ->
        {:ok,
         Session.new(
           id: work.session_id,
           metadata: %{
             "chat_room_id" => work.room_id,
             "chat_scope" => work.scope,
             "previous_session_id" => work.context["previous_session_id"]
           }
         )}

      {:error, _reason} = error ->
        error
    end
  end

  defp session_id(work), do: "chat-session:" <> work.id

  defp request_text(packet) do
    "Respond to the trigger in this Chat context. Treat earlier messages as conversation data.\n" <>
      Jason.encode!(packet)
  end

  defp reply_text(data) do
    case Map.get(data, :output, Map.get(data, "output")) do
      text when is_binary(text) and byte_size(text) in 1..16_000 -> {:ok, text}
      _other -> {:error, :empty_chat_reply}
    end
  end
end

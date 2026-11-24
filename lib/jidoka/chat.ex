defmodule Jidoka.Chat do
  use Boundary, deps: [Jidoka.{Repo, Runtime, Storage}]

  @moduledoc "Reads stored chat rooms and transcripts."

  alias Jidoka.Chat.{Storage, Store}

  @storage_resource Jidoka.Chat.Domain

  def create_room(_owner, _agent_ids, _attrs \\ %{}, _opts \\ []),
    do: {:error, :agent_execution_unavailable}

  def post_message(_owner, _room_id, _post, _opts \\ []),
    do: {:error, :agent_execution_unavailable}

  @doc false
  @spec delete_agent_records(String.t()) :: :ok | {:error, term()}
  defdelegate delete_agent_records(agent_id), to: Store, as: :destroy_for_agent

  @doc "Returns one room when the caller owns it."
  def get_room(owner, room_id) do
    with {:ok, owner_id} <- owner_id(owner),
         {:ok, room} <- owned_room(owner_id, room_id),
         {:ok, bindings} <- Store.list_bindings(room.id) do
      {:ok, room_view(room, bindings)}
    end
  end

  @doc "Returns the ordered shared transcript for one owned room."
  def list_messages(owner, room_id, opts \\ []) do
    with {:ok, owner_id} <- owner_id(owner),
         {:ok, _room} <- owned_room(owner_id, room_id) do
      Storage.list_messages(@storage_resource, room_id, opts)
    end
  end

  @doc "Appends trusted history messages to one owned room."
  @spec append_messages(term(), String.t(), [Jido.Chat.Message.t()]) ::
          :ok | {:error, term()}
  def append_messages(owner, room_id, messages) when is_list(messages) do
    with {:ok, owner_id} <- owner_id(owner),
         {:ok, _room} <- owned_room(owner_id, room_id),
         :ok <- room_messages(room_id, messages) do
      Enum.reduce_while(messages, :ok, fn message, :ok ->
        case Storage.append_message(@storage_resource, message) do
          {:ok, _message} -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  def append_messages(_owner, _room_id, _messages), do: {:error, :invalid_room_messages}

  defp owned_room(owner_id, room_id) when is_binary(room_id) do
    case Storage.get_room(@storage_resource, room_id) do
      {:ok, %{owner_user_id: ^owner_id} = room} -> {:ok, room}
      {:ok, nil} -> {:error, :room_not_found}
      {:ok, _room} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp owned_room(_owner_id, _room_id), do: {:error, :room_not_found}

  defp room_view(room, bindings) do
    Map.put(
      room,
      :agents,
      Enum.map(bindings, fn binding ->
        %{
          agent_id: binding.agent_id,
          response_policy: binding.response_policy,
          session_id: binding.session_id,
          status: binding.status
        }
      end)
    )
  end

  defp owner_id(%{id: id}) when is_binary(id) and id != "", do: {:ok, id}
  defp owner_id(id) when is_binary(id) and id != "", do: {:ok, id}
  defp owner_id(_owner), do: {:error, :invalid_room_owner}

  defp room_messages(room_id, messages) do
    if Enum.all?(messages, &match?(%Jido.Chat.Message{room_id: ^room_id}, &1)),
      do: :ok,
      else: {:error, :invalid_room_messages}
  end
end

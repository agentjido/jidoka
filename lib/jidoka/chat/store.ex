defmodule Jidoka.Chat.Store do
  @moduledoc false

  require Ash.Query

  alias Jidoka.Chat.AgentBinding

  @domain Jidoka.Chat.Domain

  def create_binding(attrs) when is_map(attrs) do
    with {:ok, existing} <- binding(attrs[:room_id], attrs[:agent_id]) do
      case existing do
        nil -> create_new_binding(attrs)
        binding -> compatible_binding(binding, attrs)
      end
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  defp create_new_binding(attrs) do
    AgentBinding
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: @domain, authorize?: false)
    |> case do
      {:ok, binding} -> {:ok, binding}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  defp compatible_binding(binding, attrs) do
    expected =
      Map.take(attrs, [:room_id, :agent_id, :participant_ref, :response_policy, :status])

    actual =
      Map.take(binding, [:room_id, :agent_id, :participant_ref, :response_policy, :status])

    if actual == expected, do: {:ok, binding}, else: {:error, :storage_conflict}
  end

  defp binding(room_id, agent_id) when is_binary(room_id) and is_binary(agent_id) do
    AgentBinding
    |> Ash.Query.filter(room_id == ^room_id and agent_id == ^agent_id)
    |> Ash.read_one(domain: @domain, authorize?: false)
    |> case do
      {:ok, binding} -> {:ok, binding}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  end

  def list_bindings(room_id) when is_binary(room_id) do
    AgentBinding
    |> Ash.Query.filter(room_id == ^room_id and status == :active)
    |> Ash.Query.sort([:agent_id, :id])
    |> Ash.read(domain: @domain, authorize?: false)
    |> case do
      {:ok, bindings} -> {:ok, bindings}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def put_session(%AgentBinding{} = binding, session_id) when is_binary(session_id) do
    binding
    |> Ash.Changeset.for_update(:update, %{session_id: session_id})
    |> Ash.update(domain: @domain, authorize?: false)
    |> case do
      {:ok, updated} -> {:ok, updated}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end
end

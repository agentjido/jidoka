defmodule Jidoka.Chat.Store do
  @moduledoc false

  require Ash.Query

  alias Jidoka.Chat.AgentBinding

  @domain Jidoka.Chat.Domain
  @target Application.compile_env(:jidoka, [:storage, :target], :server)
  @read_lock if(@target == :server, do: [lock: "FOR UPDATE"], else: [])

  @doc "Writes a binding between a room and an Agent."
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

  @doc "Lists the stored Agent bindings for a room."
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

  @doc "Checks whether the Agent has an active room binding."
  def active_agent?(room_id, agent_id) do
    case binding(room_id, agent_id) do
      {:ok, %AgentBinding{status: :active}} -> {:ok, true}
      {:ok, _binding} -> {:ok, false}
      {:error, _reason} = error -> error
    end
  end

  @doc "Deletes room bindings for an Agent."
  def destroy_for_agent(agent_id) when is_binary(agent_id) do
    result =
      Ash.transact([AgentBinding], fn ->
        query =
          AgentBinding
          |> Ash.Query.filter(agent_id == ^agent_id)
          |> Ash.Query.sort(:id)

        with {:ok, bindings} <- Ash.read(query, domain: @domain, authorize?: false) do
          destroy_bindings(bindings)
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, _error} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  def destroy_for_agent(_agent_id), do: {:error, :invalid_agent_identity}

  @doc "Checks that the selected Agent bindings match the stored bindings."
  def validate_binding_set(room_id, requested_agent_ids)
      when is_binary(room_id) and is_list(requested_agent_ids) do
    AgentBinding
    |> Ash.Query.filter(room_id == ^room_id)
    |> Ash.Query.sort([:agent_id, :id])
    |> Ash.read(domain: @domain, authorize?: false)
    |> case do
      {:ok, []} ->
        :ok

      {:ok, bindings} ->
        active_agent_ids =
          for %AgentBinding{agent_id: agent_id, status: :active} <- bindings, do: agent_id

        if length(active_agent_ids) == length(bindings) and
             Enum.sort(active_agent_ids) == Enum.sort(requested_agent_ids),
           do: :ok,
           else: {:error, :storage_conflict}

      {:error, _error} ->
        {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  @doc "Loads the binding for an update."
  def get_binding_for_update(id) when is_binary(id) do
    case Ash.get(
           AgentBinding,
           id,
           [domain: @domain, authorize?: false, not_found_error?: false] ++ @read_lock
         ) do
      {:ok, %AgentBinding{} = binding} -> {:ok, binding}
      {:ok, nil} -> {:error, :binding_not_found}
      {:error, _error} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  end

  defp destroy_bindings(bindings) do
    Enum.reduce_while(bindings, :ok, fn binding, :ok ->
      case Ash.destroy(binding, domain: @domain, authorize?: false) do
        :ok -> {:cont, :ok}
        {:ok, _binding} -> {:cont, :ok}
        {:error, _error} -> {:halt, {:error, :chat_storage_error}}
      end
    end)
  end
end

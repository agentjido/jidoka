defmodule Jidoka.Chat.TurnEvents do
  @moduledoc false

  use Ecto.Schema
  import Ecto.Query, only: [from: 2]

  alias Jidoka.Storage
  alias Phoenix.PubSub

  @queue_stages [:prepared, :retry_scheduled, :reply_published, :failed, :cancelled, :completed]
  @detail_keys ~w(reason retry_at status activation_id durability name duration_ms attempt_id
                  attempt call_id round effects model_attempt_id request_id time_to_first_chunk_ms
                  approval_id grant target_id input_digest retry_key_digest message_id link_request_id)a
  @storage_errors [DBConnection.ConnectionError, Postgrex.Error, Sediment.Error]

  schema "jidoka_chat_turn_events" do
    field :turn_id, :string
    field :at, :integer
    field :stage, :string
    field :details, :map
    field :payload, :binary
  end

  def record(turn_id, stage, at, details, payload \\ nil) do
    event = %{
      turn_id: turn_id,
      stage: Atom.to_string(stage),
      at: at,
      details: safe_details(details),
      payload: payload
    }

    {1, nil} = Storage.repo().insert_all(__MODULE__, [event], log: false)
    :ok
  rescue
    _error in @storage_errors -> {:error, :chat_storage_error}
  end

  def list(turn_id) do
    query =
      from event in __MODULE__,
        where: event.turn_id == ^turn_id,
        order_by: event.id,
        select: map(event, [:id, :at, :stage, :details])

    {:ok, Enum.map(Storage.repo().all(query), &project/1)}
  rescue
    _error in @storage_errors -> {:error, :chat_storage_error}
  end

  def model_request(turn_id, event_id) do
    query =
      from event in __MODULE__,
        where:
          event.id == ^event_id and event.turn_id == ^turn_id and event.stage == "model_request",
        select: event.payload

    case Storage.repo().one(query, log: false) do
      payload when is_binary(payload) -> Jason.decode(payload)
      nil -> {:error, :trace_payload_not_found}
    end
  rescue
    _error in @storage_errors -> {:error, :chat_storage_error}
  end

  def retry_reason(turn_id, retry_at) do
    query =
      from event in __MODULE__,
        where: event.turn_id == ^turn_id and event.stage == "retry_scheduled",
        order_by: [desc: event.id],
        limit: 1,
        select: event.details

    case Storage.repo().one(query) do
      %{"retry_at" => ^retry_at, "reason" => reason} -> reason
      _other -> nil
    end
  rescue
    _error in @storage_errors -> nil
  end

  def subscribe(target), do: PubSub.subscribe(Jidoka.PubSub, topic(target))
  def unsubscribe(target), do: PubSub.unsubscribe(Jidoka.PubSub, topic(target))

  def queued, do: PubSub.broadcast(Jidoka.PubSub, topic(:recent), :chat_trace_changed)

  def notify(turn_id, stage) do
    :ok = PubSub.broadcast(Jidoka.PubSub, topic(turn_id), {:chat_trace_changed, turn_id, stage})
    if stage in @queue_stages, do: queued(), else: :ok
  end

  defp topic(:recent), do: "chat:turn_traces"
  defp topic(turn_id), do: "chat:turn_trace:" <> turn_id

  defp safe_details(details) do
    for key <- @detail_keys, value = safe_value(details[key]), not is_nil(value), into: %{} do
      {Atom.to_string(key), value}
    end
  end

  defp safe_value(nil), do: nil
  defp safe_value(value) when is_atom(value), do: Atom.to_string(value)
  defp safe_value(value) when is_integer(value), do: value
  defp safe_value(value) when is_binary(value) and byte_size(value) <= 255, do: value
  defp safe_value(_value), do: nil

  defp project(event) do
    details =
      for key <- @detail_keys,
          value = event.details[Atom.to_string(key)],
          not is_nil(value),
          into: %{} do
        {key, value}
      end

    %{id: event.id, at: event.at, stage: event.stage, details: details}
  end
end

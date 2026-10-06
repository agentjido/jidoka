defmodule Jidoka.Actors.Replay do
  @moduledoc """
  Pure Actor event replay for the Actor Store.

  The event stream is the durable source for product definition and deployment
  intent. Jido Signals, Turns, and checkpoints stay in Jido runtime storage.
  """

  alias Jidoka.Actors.{ActorEvent, Lowerer, StoredActor}

  @created ActorEvent.created_type()
  @enabled ActorEvent.enabled_type()
  @event_version ActorEvent.event_version()

  @doc false
  @spec replay([ActorEvent.t()]) :: {:ok, [StoredActor.t()]} | {:error, term()}
  def replay(events) when is_list(events) do
    Enum.reduce_while(events, {:ok, %{}}, fn event, {:ok, actors} ->
      current = Map.get(actors, event.subject_id)

      case apply_event(current, event) do
        {:ok, actor} -> {:cont, {:ok, Map.put(actors, event.subject_id, actor)}}
        {:error, reason} -> {:halt, {:error, {:invalid_actor_event, event.id, reason}}}
      end
    end)
    |> case do
      {:ok, actors} -> {:ok, actors |> Map.values() |> Enum.sort_by(& &1.id)}
      {:error, _reason} = error -> error
    end
  end

  defp apply_event(nil, %ActorEvent{
         subject_version: 1,
         event_type: @created,
         event_version: @event_version,
         subject_id: subject_id,
         data: %{
           "definition" => %{"id" => subject_id} = document,
           "enabled" => false,
           "activation" => activation
         },
         inserted_at: inserted_at
       }) do
    with {:ok, activation} <- activation(activation),
         {:ok, actor} <- Lowerer.lower(document, activation: activation) do
      {:ok, StoredActor.from_document(actor.document, actor.activation, inserted_at)}
    end
  end

  defp apply_event(nil, %ActorEvent{event_type: @created}),
    do: {:error, :invalid_actor_created_event}

  defp apply_event(%StoredActor{version: version} = actor, %ActorEvent{
         subject_id: subject_id,
         subject_version: event_version,
         event_type: @enabled,
         event_version: @event_version,
         data: %{"enabled" => true},
         inserted_at: inserted_at
       })
       when subject_id == actor.id and event_version == version + 1 and actor.enabled == false do
    {:ok, %{actor | enabled: true, version: event_version, updated_at: inserted_at}}
  end

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @created}),
    do: {:error, :actor_already_created}

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @enabled}),
    do: {:error, :invalid_actor_enabled_event}

  defp apply_event(_actor, %ActorEvent{event_type: event_type}),
    do: {:error, {:unsupported_actor_event, event_type}}

  defp activation("eager"), do: {:ok, :eager}
  defp activation("lazy"), do: {:ok, :lazy}
  defp activation(_value), do: {:error, :invalid_actor_activation}
end

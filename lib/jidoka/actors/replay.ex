defmodule Jidoka.Actors.Replay do
  @moduledoc """
  Pure Actor event replay for the Actor Store.

  The event stream is the durable source for product definition and deployment
  intent. Jido Signals, Turns, and checkpoints stay in Jido runtime storage.
  """

  alias Jidoka.Actors.{ActorEvent, Lowerer, StoredActor}

  @created ActorEvent.created_type()
  @revised ActorEvent.revised_type()
  @enabled ActorEvent.enabled_type()
  @disabled ActorEvent.disabled_type()
  @archived ActorEvent.archived_type()
  @activation_changed ActorEvent.activation_changed_type()
  @definition_prepared ActorEvent.definition_prepared_type()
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
      {:ok, actors} ->
        actors =
          actors
          |> Map.values()
          |> Enum.reject(&match?({:archived, %StoredActor{}}, &1))
          |> Enum.sort_by(& &1.id)

        {:ok, actors}

      {:error, _reason} = error ->
        error
    end
  end

  defp apply_event(nil, %ActorEvent{
         subject_version: 1,
         event_type: @created,
         event_version: @event_version,
         subject_id: subject_id,
         data: %{
           "definition" => %{"id" => subject_id} = document,
           "definition_version" => 1,
           "definition_status" => "ready",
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

  defp apply_event(
         %StoredActor{
           stream_version: stream_version,
           definition_version: definition_version,
           definition_status: :ready,
           enabled: false
         } = actor,
         %ActorEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @revised,
           event_version: @event_version,
           data:
             %{
               "definition" => %{"id" => subject_id} = document,
               "definition_version" => event_definition_version,
               "definition_status" => definition_status,
               "state_policy" => state_policy
             } = data,
           inserted_at: inserted_at
         }
       )
       when subject_id == actor.id and event_stream_version == stream_version + 1 and
              event_definition_version == definition_version + 1 do
    with :ok <- revision_provenance(data, event_definition_version),
         {:ok, definition_status} <- definition_transition(definition_status, state_policy),
         {:ok, revised} <- Lowerer.lower(document, activation: actor.activation) do
      stored = StoredActor.from_document(revised.document, actor.activation, actor.inserted_at)

      {:ok,
       %{
         stored
         | stream_version: event_stream_version,
           definition_version: event_definition_version,
           definition_status: definition_status,
           updated_at: inserted_at
       }}
    end
  end

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @revised}),
    do: {:error, :invalid_actor_revised_event}

  defp apply_event(
         %StoredActor{
           stream_version: stream_version,
           definition_version: definition_version,
           definition_status: :reset_pending,
           enabled: false
         } = actor,
         %ActorEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @definition_prepared,
           event_version: @event_version,
           data: %{
             "definition_version" => event_definition_version,
             "definition_status" => "ready"
           },
           inserted_at: inserted_at
         }
       )
       when subject_id == actor.id and event_stream_version == stream_version + 1 and
              event_definition_version == definition_version do
    {:ok,
     %{
       actor
       | stream_version: event_stream_version,
         definition_status: :ready,
         updated_at: inserted_at
     }}
  end

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @definition_prepared}),
    do: {:error, :invalid_actor_definition_prepared_event}

  defp apply_event(
         %StoredActor{
           stream_version: stream_version,
           definition_status: :ready,
           enabled: false
         } = actor,
         %ActorEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @activation_changed,
           event_version: @event_version,
           data: %{"activation" => activation},
           inserted_at: inserted_at
         }
       )
       when subject_id == actor.id and event_stream_version == stream_version + 1 do
    with {:ok, activation} <- activation(activation) do
      {:ok,
       %{
         actor
         | activation: activation,
           stream_version: event_stream_version,
           updated_at: inserted_at
       }}
    end
  end

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @activation_changed}),
    do: {:error, :invalid_actor_activation_changed_event}

  defp apply_event(
         %StoredActor{stream_version: stream_version, definition_status: :ready} = actor,
         %ActorEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @enabled,
           event_version: @event_version,
           data: %{"enabled" => true},
           inserted_at: inserted_at
         }
       )
       when subject_id == actor.id and event_stream_version == stream_version + 1 and
              actor.enabled == false do
    {:ok, %{actor | enabled: true, stream_version: event_stream_version, updated_at: inserted_at}}
  end

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @created}),
    do: {:error, :actor_already_created}

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @enabled}),
    do: {:error, :invalid_actor_enabled_event}

  defp apply_event(
         %StoredActor{stream_version: stream_version, enabled: true} = actor,
         %ActorEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @disabled,
           event_version: @event_version,
           data: %{"enabled" => false},
           inserted_at: inserted_at
         }
       )
       when subject_id == actor.id and event_stream_version == stream_version + 1 do
    {:ok,
     %{actor | enabled: false, stream_version: event_stream_version, updated_at: inserted_at}}
  end

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @disabled}),
    do: {:error, :invalid_actor_disabled_event}

  defp apply_event(
         %StoredActor{
           stream_version: stream_version,
           definition_status: :ready,
           enabled: false
         } = actor,
         %ActorEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @archived,
           event_version: @event_version,
           data: %{"archived" => true},
           inserted_at: inserted_at
         }
       )
       when subject_id == actor.id and event_stream_version == stream_version + 1 do
    {:ok, {:archived, %{actor | stream_version: event_stream_version, updated_at: inserted_at}}}
  end

  defp apply_event(%StoredActor{}, %ActorEvent{event_type: @archived}),
    do: {:error, :invalid_actor_archived_event}

  defp apply_event({:archived, %StoredActor{}}, %ActorEvent{}),
    do: {:error, :actor_already_archived}

  defp apply_event(_actor, %ActorEvent{event_type: event_type}),
    do: {:error, {:unsupported_actor_event, event_type}}

  defp definition_transition("ready", "preserve"), do: {:ok, :ready}
  defp definition_transition("reset_pending", "reset"), do: {:ok, :reset_pending}

  defp definition_transition(_status, _policy),
    do: {:error, :invalid_actor_definition_transition}

  defp revision_provenance(data, definition_version) do
    case Map.get(data, "restored_from_definition_version") do
      nil ->
        :ok

      restored_from
      when is_integer(restored_from) and restored_from > 0 and
             restored_from < definition_version ->
        :ok

      _invalid ->
        {:error, :invalid_actor_definition_provenance}
    end
  end

  defp activation("eager"), do: {:ok, :eager}
  defp activation("lazy"), do: {:ok, :lazy}
  defp activation(_value), do: {:error, :invalid_actor_activation}
end

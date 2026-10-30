defmodule Jidoka.Agents.Replay do
  @moduledoc """
  Pure Agent event replay for the Agent Store.

  The event stream is the durable source for product definition and deployment
  intent. Jido Signals, Turns, and checkpoints stay in Jido runtime storage.
  """

  alias Jidoka.Agents.{AgentEvent, Lowerer, StoredAgent}

  @created AgentEvent.created_type()
  @revised AgentEvent.revised_type()
  @enabled AgentEvent.enabled_type()
  @disabled AgentEvent.disabled_type()
  @archived AgentEvent.archived_type()
  @activation_changed AgentEvent.activation_changed_type()
  @definition_prepared AgentEvent.definition_prepared_type()
  @event_version AgentEvent.event_version()

  @doc false
  @spec replay([AgentEvent.t()]) :: {:ok, [StoredAgent.t()]} | {:error, term()}
  def replay(events) when is_list(events) do
    Enum.reduce_while(events, {:ok, %{}}, fn event, {:ok, agents} ->
      current = Map.get(agents, event.subject_id)

      case apply_event(current, event) do
        {:ok, agent} -> {:cont, {:ok, Map.put(agents, event.subject_id, agent)}}
        {:error, reason} -> {:halt, {:error, {:invalid_agent_event, event.id, reason}}}
      end
    end)
    |> case do
      {:ok, agents} ->
        agents =
          agents
          |> Map.values()
          |> Enum.reject(&match?({:archived, %StoredAgent{}}, &1))
          |> Enum.sort_by(& &1.id)

        {:ok, agents}

      {:error, _reason} = error ->
        error
    end
  end

  defp apply_event(nil, %AgentEvent{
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
         {:ok, agent} <- Lowerer.lower(document, activation: activation) do
      {:ok, StoredAgent.from_document(agent.document, agent.activation, inserted_at)}
    end
  end

  defp apply_event(nil, %AgentEvent{event_type: @created}),
    do: {:error, :invalid_agent_created_event}

  defp apply_event(
         %StoredAgent{
           stream_version: stream_version,
           definition_version: definition_version,
           definition_status: :ready,
           enabled: false
         } = agent,
         %AgentEvent{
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
       when subject_id == agent.id and event_stream_version == stream_version + 1 and
              event_definition_version == definition_version + 1 do
    with :ok <- revision_provenance(data, event_definition_version),
         {:ok, definition_status} <- definition_transition(definition_status, state_policy),
         {:ok, revised} <- Lowerer.lower(document, activation: agent.activation) do
      stored = StoredAgent.from_document(revised.document, agent.activation, agent.inserted_at)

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

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @revised}),
    do: {:error, :invalid_agent_revised_event}

  defp apply_event(
         %StoredAgent{
           stream_version: stream_version,
           definition_version: definition_version,
           definition_status: :reset_pending,
           enabled: false
         } = agent,
         %AgentEvent{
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
       when subject_id == agent.id and event_stream_version == stream_version + 1 and
              event_definition_version == definition_version do
    {:ok,
     %{
       agent
       | stream_version: event_stream_version,
         definition_status: :ready,
         updated_at: inserted_at
     }}
  end

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @definition_prepared}),
    do: {:error, :invalid_agent_definition_prepared_event}

  defp apply_event(
         %StoredAgent{
           stream_version: stream_version,
           definition_status: :ready,
           enabled: false
         } = agent,
         %AgentEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @activation_changed,
           event_version: @event_version,
           data: %{"activation" => activation},
           inserted_at: inserted_at
         }
       )
       when subject_id == agent.id and event_stream_version == stream_version + 1 do
    with {:ok, activation} <- activation(activation) do
      {:ok,
       %{
         agent
         | activation: activation,
           stream_version: event_stream_version,
           updated_at: inserted_at
       }}
    end
  end

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @activation_changed}),
    do: {:error, :invalid_agent_activation_changed_event}

  defp apply_event(
         %StoredAgent{stream_version: stream_version, definition_status: :ready} = agent,
         %AgentEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @enabled,
           event_version: @event_version,
           data: %{"enabled" => true},
           inserted_at: inserted_at
         }
       )
       when subject_id == agent.id and event_stream_version == stream_version + 1 and
              agent.enabled == false do
    {:ok, %{agent | enabled: true, stream_version: event_stream_version, updated_at: inserted_at}}
  end

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @created}),
    do: {:error, :agent_already_created}

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @enabled}),
    do: {:error, :invalid_agent_enabled_event}

  defp apply_event(
         %StoredAgent{stream_version: stream_version, enabled: true} = agent,
         %AgentEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @disabled,
           event_version: @event_version,
           data: %{"enabled" => false},
           inserted_at: inserted_at
         }
       )
       when subject_id == agent.id and event_stream_version == stream_version + 1 do
    {:ok,
     %{agent | enabled: false, stream_version: event_stream_version, updated_at: inserted_at}}
  end

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @disabled}),
    do: {:error, :invalid_agent_disabled_event}

  defp apply_event(
         %StoredAgent{
           stream_version: stream_version,
           definition_status: :ready,
           enabled: false
         } = agent,
         %AgentEvent{
           subject_id: subject_id,
           subject_version: event_stream_version,
           event_type: @archived,
           event_version: @event_version,
           data: %{"archived" => true},
           inserted_at: inserted_at
         }
       )
       when subject_id == agent.id and event_stream_version == stream_version + 1 do
    {:ok, {:archived, %{agent | stream_version: event_stream_version, updated_at: inserted_at}}}
  end

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @archived}),
    do: {:error, :invalid_agent_archived_event}

  defp apply_event({:archived, %StoredAgent{}}, %AgentEvent{}),
    do: {:error, :agent_already_archived}

  defp apply_event(_agent, %AgentEvent{event_type: event_type}),
    do: {:error, {:unsupported_agent_event, event_type}}

  defp definition_transition("ready", "preserve"), do: {:ok, :ready}
  defp definition_transition("reset_pending", "reset"), do: {:ok, :reset_pending}

  defp definition_transition(_status, _policy),
    do: {:error, :invalid_agent_definition_transition}

  defp revision_provenance(data, definition_version) do
    case Map.get(data, "restored_from_definition_version") do
      nil ->
        :ok

      restored_from
      when is_integer(restored_from) and restored_from > 0 and
             restored_from < definition_version ->
        :ok

      _invalid ->
        {:error, :invalid_agent_definition_provenance}
    end
  end

  defp activation("eager"), do: {:ok, :eager}
  defp activation("lazy"), do: {:ok, :lazy}
  defp activation(_value), do: {:error, :invalid_agent_activation}
end

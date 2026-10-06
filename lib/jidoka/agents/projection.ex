defmodule Jidoka.Agents.Projection do
  @moduledoc """
  Pure Agent event replay for the Agent Store.

  The event stream is the durable source for product definition and deployment
  intent. Jido Signals, Turns, and checkpoints stay in Jido runtime storage.
  """

  alias Jidoka.Agents.{AgentEvent, Lowerer, StoredAgent}

  @created AgentEvent.created_type()
  @started AgentEvent.started_type()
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
      {:ok, agents} -> {:ok, agents |> Map.values() |> Enum.sort_by(& &1.id)}
      {:error, _reason} = error -> error
    end
  end

  defp apply_event(nil, %AgentEvent{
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
         {:ok, lowering} <- Lowerer.lower(document) do
      {:ok, StoredAgent.from_document(lowering.document, activation, inserted_at)}
    end
  end

  defp apply_event(nil, %AgentEvent{event_type: @created}),
    do: {:error, :invalid_agent_created_event}

  defp apply_event(%StoredAgent{version: version} = agent, %AgentEvent{
         subject_id: subject_id,
         subject_version: event_version,
         event_type: @started,
         event_version: @event_version,
         data: %{"enabled" => true},
         inserted_at: inserted_at
       })
       when subject_id == agent.id and event_version == version + 1 and agent.enabled == false do
    {:ok, %{agent | enabled: true, version: event_version, updated_at: inserted_at}}
  end

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @created}),
    do: {:error, :agent_already_created}

  defp apply_event(%StoredAgent{}, %AgentEvent{event_type: @started}),
    do: {:error, :invalid_agent_started_event}

  defp apply_event(_agent, %AgentEvent{event_type: event_type}),
    do: {:error, {:unsupported_agent_event, event_type}}

  defp activation("eager"), do: {:ok, :eager}
  defp activation("lazy"), do: {:ok, :lazy}
  defp activation(_value), do: {:error, :invalid_agent_activation}
end

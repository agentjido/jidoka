defmodule Jidoka.Agents.Store.EventCodec do
  @moduledoc false

  alias Jidoka.Agents.{AgentEvent, DerivedAgent}

  @subject_type AgentEvent.subject_type()
  @created AgentEvent.created_type()
  @revised AgentEvent.revised_type()
  @event_version AgentEvent.event_version()

  @doc false
  @spec created(DerivedAgent.t()) :: map()
  def created(%DerivedAgent{} = agent) do
    %{
      subject_type: @subject_type,
      subject_id: agent.id,
      subject_version: 1,
      event_type: @created,
      event_version: @event_version,
      data: %{
        "definition" => agent.document,
        "definition_version" => 1,
        "definition_status" => "ready",
        "enabled" => false,
        "activation" => Atom.to_string(agent.activation)
      },
      metadata: %{}
    }
  end

  @doc false
  @spec revision_data(map(), pos_integer(), atom(), atom(), keyword()) :: map()
  def revision_data(document, definition_version, definition_status, state_policy, opts) do
    %{
      "definition" => document,
      "definition_version" => definition_version,
      "definition_status" => Atom.to_string(definition_status),
      "state_policy" => Atom.to_string(state_policy)
    }
    |> maybe_put(
      "restored_from_definition_version",
      Keyword.get(opts, :restored_from_definition_version)
    )
  end

  @doc false
  @spec definition_history([AgentEvent.t()]) :: {:ok, [map()]} | {:error, term()}
  def definition_history(events) do
    events
    |> Enum.reduce_while({:ok, [], 0, 0}, fn event, {:ok, values, last_definition, last_stream} ->
      case history_entry(event, last_definition, last_stream) do
        {:ok, value} ->
          {:cont, {:ok, [value | values], value.definition_version, value.stream_version}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, values, _definition_version, _stream_version} -> {:ok, Enum.reverse(values)}
      {:error, _reason} = error -> error
    end
  end

  @doc false
  @spec audit_value(AgentEvent.t()) :: map()
  def audit_value(event) do
    Map.take(event, [
      :id,
      :subject_type,
      :subject_id,
      :subject_version,
      :event_type,
      :event_version,
      :data,
      :metadata,
      :inserted_at
    ])
  end

  @doc false
  @spec public_value(AgentEvent.t()) :: map()
  def public_value(event) do
    %{
      stream_version: event.subject_version,
      event_type: event.event_type,
      event_version: event.event_version,
      data: event.data,
      metadata: event.metadata,
      occurred_at: event.inserted_at
    }
  end

  defp history_entry(
         %AgentEvent{
           subject_version: 1,
           event_type: @created,
           data: %{"definition" => document, "definition_version" => 1},
           inserted_at: created_at
         },
         0,
         0
       )
       when is_map(document) do
    {:ok,
     %{
       definition_version: 1,
       stream_version: 1,
       document: document,
       created_at: created_at
     }}
  end

  defp history_entry(
         %AgentEvent{
           subject_version: stream_version,
           event_type: @revised,
           data:
             %{
               "definition" => document,
               "definition_version" => definition_version,
               "state_policy" => state_policy
             } = data,
           inserted_at: created_at
         },
         last_definition,
         last_stream
       )
       when is_map(document) and definition_version == last_definition + 1 and
              stream_version > last_stream and state_policy in ["preserve", "reset"] do
    value = %{
      definition_version: definition_version,
      stream_version: stream_version,
      document: document,
      created_at: created_at,
      state_policy: state_policy(state_policy)
    }

    case Map.get(data, "restored_from_definition_version") do
      nil ->
        {:ok, value}

      restored_from
      when is_integer(restored_from) and restored_from > 0 and
             restored_from < definition_version ->
        {:ok, Map.put(value, :restored_from_definition_version, restored_from)}

      _invalid ->
        {:error, :invalid_agent_definition_history}
    end
  end

  defp history_entry(_event, _last_definition, _last_stream),
    do: {:error, :invalid_agent_definition_history}

  defp state_policy("preserve"), do: :preserve
  defp state_policy("reset"), do: :reset

  defp maybe_put(data, _key, nil), do: data
  defp maybe_put(data, key, value), do: Map.put(data, key, value)
end

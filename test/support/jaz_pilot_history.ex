defmodule JidokaTest.JazPilotHistory do
  @moduledoc false

  alias Jidoka.Runtime.RepairHandoff

  # This operation is registered only by the pilot. Lua cannot set the
  # runtime principal or Turn ID used to validate the reference.
  def call("pilot.history.read", %{"ref" => ref} = args, %{principal: principal, turn_id: turn})
      when map_size(args) == 1 do
    case Application.get_env(:jidoka, __MODULE__) do
      %{ref: ^ref, principal: ^principal, child_turn: ^turn, source: source, observer: observer} =
          binding ->
        result = read(binding, source)
        send(observer, {:pilot_history_read, turn, elem(result, 0)})
        result

      _other ->
        {:error, :forbidden}
    end
  end

  def call(_operation, _args, _context), do: {:error, :forbidden}

  defp read(binding, source) do
    {:agent, agent} = binding.principal

    scope = %{
      child_agent: agent,
      child_turn: binding.child_turn,
      expires_at: binding.expires_at,
      room_id: source.room_id,
      owner_id: binding.owner_id,
      refs: [
        %{
          "session_id" => source.session_id,
          "turn_id" => source.turn_id,
          "sequence" => source.sequence
        }
      ]
    }

    request = %{name: "read_repair_evidence", arguments: %{}}
    context = %{agent_id: agent, turn_id: binding.child_turn}

    case RepairHandoff.run_tool(request, scope, context) do
      {:ok, %{entries: [%{next_text_offset: nil} = entry]}} ->
        {:ok, Map.take(entry, [:turn_id, :text])}

      _unavailable ->
        {:error, :evidence_unavailable}
    end
  end
end

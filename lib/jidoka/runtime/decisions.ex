defmodule Jidoka.Runtime.Decisions do
  @moduledoc false

  alias Jido.Codec.Term
  alias Jido.Signal
  alias Jidoka.Runtime.{Operations, Reviews, SessionStore, WorkStore}

  @batch 50

  @doc "Lists only the human waits the host permits this caller to see."
  def list(caller) do
    with {:ok, policy} <- policy(caller) do
      collect(policy, caller, "", [])
    end
  end

  defp collect(policy, caller, cursor, acc) do
    with {:ok, rows} <- WorkStore.pending(cursor, @batch) do
      acc =
        for row <- rows,
            decision <- visible(policy, caller, Operations.observe(row)),
            reduce: acc do
          decisions -> [decision | decisions]
        end

      if length(rows) < @batch,
        do: {:ok, Enum.reverse(acc)},
        else: collect(policy, caller, List.last(rows).agent_id, acc)
    end
  end

  defp visible(policy, caller, row) do
    for wait <- row.waits,
        {:ok, decision, _} <- [describe(policy, row, wait)],
        authorized?(policy, caller, :list, decision) do
      decision
    end
  end

  # The submitted row is only a reference. Resolve the choices again and
  # authorize the current caller against the current decision.
  @doc "Rebuilds the decision from the current wait and checks access before constructing the reply."
  def resolve(caller, %{status: :waiting} = op, ref, choice) do
    with {:ok, policy} <- policy(caller),
         %{} = wait <- Enum.find(op.waits, &(&1.id == ref[:wait_id])),
         {:ok, decision, choices} <- describe(policy, op, wait),
         :ok <- authorize(policy, caller, decision),
         true <- decision == ref,
         {:ok, {event, data}} <- Map.fetch(choices, choice),
         {:ok, signal} <- Signal.new(event, data, source: "/jidoka/decisions") do
      {:ok, {wait.turn_id, wait.id}, signal}
    else
      :error -> {:error, :invalid_choice}
      {:error, :forbidden} = error -> error
      _ -> {:error, :stale_decision}
    end
  end

  def resolve(_, _, _, _), do: {:error, :stale_decision}

  @doc "Returns the tool call that a listed review decision would approve."
  def proposal(caller, %{agent_id: agent, operation_id: operation, evidence: [id]} = decision)
      when not is_struct(decision) do
    with {:ok, policy} <- policy(caller),
         :ok <- authorize(policy, caller, decision),
         {:ok, %{id: ^id} = review} <- Reviews.fetch(agent, operation) do
      {:ok, Map.take(review, [:tool, :arguments, :expires_at_ms])}
    else
      {:error, :forbidden} = error -> error
      _other -> {:error, :stale_decision}
    end
  end

  def proposal(_caller, _decision), do: {:error, :stale_decision}

  defp describe(_policy, _op, %{events: []}), do: :ignore

  defp describe(policy, op, wait) do
    target = %{
      agent_id: op.agent_id,
      definition_id: op.definition_id,
      definition_version: op.definition_version,
      operation_id: SessionStore.headless_id(op.agent_id, op.turn_id),
      turn_id: wait.turn_id,
      wait_id: wait.id,
      path: wait.path,
      events: wait.events
    }

    with {:ok, %{prompt: prompt, choices: choices, evidence: evidence}} <- policy.describe(target),
         true <- valid?(prompt, choices, evidence, wait.events) do
      wording = %{prompt: prompt, choices: Map.keys(choices) |> Enum.sort(), evidence: evidence}
      revision = fingerprint({target, wording, choices})

      decision =
        target |> Map.drop([:events, :path]) |> Map.merge(wording) |> Map.put(:revision, revision)

      {:ok, decision, choices}
    else
      _ -> :ignore
    end
  rescue
    _ -> :ignore
  end

  defp valid?(prompt, choices, evidence, events) do
    text?(prompt, 2_048) and is_list(evidence) and length(evidence) <= 32 and
      Enum.all?(evidence, &reference?/1) and valid_choices?(choices, events)
  end

  defp valid_choices?(choices, events) do
    is_map(choices) and map_size(choices) in 1..32 and
      Enum.all?(choices, fn
        {label, {event, data}} when is_map(data) and not is_struct(data) ->
          text?(label, 128) and event in events and Term.valid?(data)

        _ ->
          false
      end)
  end

  defp text?(s, max), do: is_binary(s) and byte_size(s) in 1..max and String.valid?(s)

  defp reference?(s) do
    text?(s, 255) and Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9._:\/-]*\z/, s) and
      not String.contains?(s, "://")
  end

  defp fingerprint(value) do
    bytes = :erlang.term_to_binary(value, [:deterministic])
    Base.url_encode64(:crypto.hash(:sha256, bytes), padding: false)
  end

  defp policy(nil), do: {:error, :forbidden}

  defp policy(_caller) do
    case Application.get_env(:jidoka, :decision_policy) do
      module when is_atom(module) and not is_nil(module) -> {:ok, module}
      _ -> {:error, :forbidden}
    end
  end

  defp authorize(policy, caller, decision) do
    if authorized?(policy, caller, :answer, decision), do: :ok, else: {:error, :forbidden}
  end

  defp authorized?(policy, caller, action, decision) do
    policy.authorize?(caller, action, decision) == true
  rescue
    _ -> false
  end
end

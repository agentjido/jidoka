defmodule Jidoka.Runtime.Run do
  @moduledoc false

  alias Jido.Agent.Route
  alias Jido.Signal
  alias Jidoka.Runtime

  @doc "Runs one text request or Signal and returns its saved outcome."
  @spec run(String.t(), String.t() | Signal.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def run(id, input, opts) when is_binary(id) and byte_size(id) in 1..255 do
    with {:ok, signal} <- request(input, opts),
         mode = if(is_binary(input), do: :text, else: :signal),
         {:ok, saved} <- Runtime.run_headless(id, signal, host_run: mode) do
      case saved do
        %{"status" => "completed"} -> {:ok, saved}
        _ -> {:error, {:run_failed, saved}}
      end
    end
  end

  def run(_, _, _), do: {:error, :invalid_agent_id}

  @doc "Tracks a host request using the same identity rules as run/3."
  def start_operation(id, input, opts) when is_binary(id) and byte_size(id) in 1..255 do
    {wait, opts} = Keyword.pop(opts, :wait, :infinity)

    with {:ok, signal} <- request(input, opts) do
      mode = if is_binary(input), do: :text, else: :signal
      operation = Runtime.SessionStore.headless_id(id, signal.id)

      run = fn -> run_operation(id, signal, mode, operation) end

      case Runtime.HeadlessTasks.bounded(run, wait) do
        {:done, {:error, :busy}} when wait != :infinity -> started(operation, {:error, :busy})
        {:done, result} -> result
        :pending -> started(operation, {:ok, unsaved(operation, id, signal.id)})
      end
    end
  end

  def start_operation(_, _, _), do: {:error, :invalid_agent_id}

  defp run_operation(id, signal, mode, operation) do
    case Runtime.run_headless(id, signal, host_run: mode, operation: true) do
      {:ok, _} -> Runtime.Operations.read(operation)
      {:error, {:turn_outcome_unknown, _}} -> Runtime.get_operation(operation)
      error -> error
    end
  end

  # The request runs now. Report its saved state, which a repeat also returns.
  defp started(operation, otherwise) do
    case Runtime.Operations.read(operation) do
      {:ok, _operation} = found -> found
      {:error, _reason} -> otherwise
    end
  end

  defp unsaved(operation, agent, turn) do
    %{
      id: operation,
      agent_id: agent,
      definition_id: nil,
      definition_version: nil,
      turn_id: turn,
      status: :reserved,
      waits: [],
      result: nil
    }
  end

  defp request(%Signal{type: "jido.ai.request", data: data}, [])
       when is_map_key(data, :connection) or is_map_key(data, "connection") or
              is_map_key(data, :connection_id) or is_map_key(data, "connection_id") or
              is_map_key(data, :jido_ai_inference_binding) or
              is_map_key(data, "jido_ai_inference_binding"),
       do: {:error, :invalid_run_request}

  defp request(%Signal{id: id, type: type, source: source} = signal, [])
       when is_binary(id) and byte_size(id) in 1..255 and is_binary(type) and
              is_binary(source) and source != "",
       do: {:ok, signal}

  defp request(text, []) when is_binary(text), do: request(text, turn_id: Jido.Id.uuid7())

  defp request(text, turn_id: id)
       when is_binary(text) and text != "" and is_binary(id) and byte_size(id) in 1..255 do
    if String.valid?(text) and String.valid?(id) do
      Signal.new("jido.ai.request", %{input: text, stream: false}, source: "/jidoka/run", id: id)
    else
      {:error, :invalid_run_request}
    end
  end

  defp request(_, _), do: {:error, :invalid_run_request}

  @doc """
  Identifies the work for a retry under the same Agent and Turn ID.

  Atom and string keys have the same meaning after restore. Reject a map
  that contains both forms of the same key.
  """
  @spec digest(Signal.t()) :: {:ok, String.t()} | {:error, :invalid_run_request}
  def digest(%Signal{type: type, source: source, data: data}) do
    bytes = :erlang.term_to_binary({1, type, source, canonical(data)}, [:deterministic])
    {:ok, "v1:" <> Base.url_encode64(:crypto.hash(:sha256, bytes), padding: false)}
  catch
    :invalid_run_request -> {:error, :invalid_run_request}
  end

  defp canonical(map) when is_map(map) and not is_struct(map) do
    Enum.reduce(map, %{}, fn {key, value}, acc ->
      key = if is_atom(key), do: Atom.to_string(key), else: key
      if not is_binary(key) or Map.has_key?(acc, key), do: throw(:invalid_run_request)
      Map.put(acc, key, canonical(value))
    end)
  end

  defp canonical(list) when is_list(list), do: Enum.map(list, &canonical/1)
  defp canonical(v) when is_binary(v) or is_number(v) or is_atom(v), do: v
  defp canonical(_), do: throw(:invalid_run_request)

  @doc "Checks that the saved route can return a reply for this host request."
  @spec check_route(map(), Signal.t(), keyword()) :: :ok | {:error, :unsupported_run_route}
  def check_route(definition, signal, opts) do
    case opts[:host_run] do
      nil ->
        :ok

      mode ->
        case {mode, Route.select(definition, signal.type)} do
          {:text, {:ok, %{path: "jido.ai.request", reply: %{type: "jido.ai.response"}}}} ->
            :ok

          {:signal, {:ok, %{reply: %{}, handler: %{kind: kind}}}} when kind in [:action, :flow] ->
            :ok

          _ ->
            {:error, :unsupported_run_route}
        end
    end
  end
end

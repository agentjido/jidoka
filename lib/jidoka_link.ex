defmodule JidokaLink do
  use Boundary, top_level?: true, deps: [Jidoka], exports: [BrowserAuth]

  @moduledoc """
  The client boundary for the Jidoka backend.

  The Elixir facade builds a Signal and calls `handle/2`. Published operations
  use their versioned schemas. Local operations carry Elixir arguments and
  return the original values in the caller's process.

  For a Signal request, the caller supplies a trusted context. An adapter
  builds this context from authenticated identity and grants. Each grant
  names one operation and one target. Signal fields contain request data.
  """

  alias Jido.Signal
  alias JidokaLink.{Catalog, Middleware}
  alias JidokaLink.Signals.LocalRequest

  import JidokaLink.Facade, only: [defsignal: 2]

  @type grant :: {operation_id :: String.t(), target_id :: String.t()}
  @type context :: %{
          required(:principal) => {:human | :agent | :peer, String.t()},
          required(:grants) => MapSet.t(grant())
        }

  @doc "Calls an in-process Agent or Action workbench operation."
  defsignal(agents(request), [:agents, request])

  @doc "Calls a published Agent operation and unwraps its Signal reply."
  defsignal(agents(context, request), [context, :agents, request])

  @doc "Calls an inference settings operation."
  defsignal(inference(request), [:inference, request])

  @doc "Calls a first-run setup operation."
  defsignal(onboarding(request), [:onboarding, request])

  @doc "Calls an in-process authentication operation."
  defsignal(authentication(request), [:authentication, request])

  @doc "Reads the system workbench status."
  defsignal(system_health(), [:system, :health])

  @doc "Handles one request and returns a Signal that refers to the request ID."
  @spec handle(context() | {:in_process, pid()}, Signal.t()) ::
          {:ok, Signal.t()} | {:error, :invalid_context | :invalid_signal}
  def handle(context, %Signal{} = signal) do
    request = Middleware.run(:inbound, signal)

    with {:ok, reply} <- handle_request(context, request) do
      {:ok, Middleware.run(:outbound, reply)}
    end
  end

  def handle(_context, _request), do: {:error, :invalid_signal}

  defp handle_request(%{principal: {kind, principal_id}, grants: %MapSet{} = grants}, signal)
       when kind in [:human, :agent, :peer] and is_binary(principal_id) and principal_id != "" do
    dispatch(signal, grants)
  end

  defp handle_request({:in_process, caller}, signal) when caller == self() do
    dispatch(signal, :in_process)
  end

  defp handle_request(_context, _request), do: {:error, :invalid_context}

  defp dispatch(signal, access) do
    case Catalog.run(signal, access) do
      {:error, :invalid_signal} -> {:error, :invalid_signal}
      result -> reply(signal.id, result)
    end
  end

  defp call_facade(group, request) do
    with {:ok, operation, args} <- request_parts(request) do
      signal =
        Signal.new!(
          LocalRequest.type(),
          %{"operation" => "#{group}.#{operation}", "args" => args},
          source: "/jidoka/link/local",
          dataschema: LocalRequest.dataschema()
        )

      with {:ok, result} <- unwrap_reply({:in_process, self()}, signal), do: result
    end
  end

  defp call_facade(context, group, request) do
    with {:ok, operation, args} <- request_parts(request),
         {:ok, signal} <- Catalog.facade_request(group, operation, args) do
      unwrap_reply(context, signal)
    else
      {:error, code} -> {:error, %{"code" => Atom.to_string(code)}}
    end
  end

  defp request_parts(operation) when is_atom(operation), do: {:ok, operation, []}

  defp request_parts(request)
       when is_tuple(request) and tuple_size(request) > 0 and is_atom(elem(request, 0)) do
    [operation | args] = Tuple.to_list(request)
    {:ok, operation, args}
  end

  defp request_parts(_request), do: {:error, :invalid_input}

  defp unwrap_reply(context, request) do
    case handle(context, request) do
      {:ok, %Signal{data: %{"status" => "ok", "result" => result}}} -> {:ok, result}
      {:ok, %Signal{data: %{"status" => "error", "error" => error}}} -> {:error, error}
      {:error, _reason} = error -> error
    end
  end

  defp reply(request_id, result) do
    reply =
      Signal.new!("jidoka.link.reply", reply_data(result),
        source: "/jidoka/link",
        dataschema: "urn:jidoka:link:reply:1",
        extensions: %{"linkreplyto" => request_id}
      )

    {:ok, reply}
  end

  defp reply_data({:ok, result}), do: %{"status" => "ok", "result" => result}
  defp reply_data({:local_result, result}), do: %{"status" => "ok", "result" => result}

  defp reply_data({:error, %{"code" => _code} = error}) do
    %{"status" => "error", "error" => error}
  end

  defp reply_data({:error, code})
       when code in [:unknown_operation, :invalid_input, :forbidden],
       do: error_data(Atom.to_string(code))

  defp reply_data({:error, _reason}), do: error_data("operation_failed")

  defp error_data(code), do: %{"status" => "error", "error" => %{"code" => code}}
end

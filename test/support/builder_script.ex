defmodule JidokaTest.BuilderScript do
  @moduledoc false
  # A scripted model for The Builder. Each step sees the model call number
  # and the newest message, and returns tool calls or the final text.

  import Mimic

  alias ReqLLM.{Context, Response, ToolCall}

  @doc """
  Stubs the model with a function of the newest message.

  The function returns `{:call, name, arguments}`, `{:say, text}` or
  `{:hold, step}`, which sends `{:held, pid}` to the test and waits for
  `:release`. The test process receives `{:model, message}` for every call.
  """
  def install(step) when is_function(step, 1) do
    test = self()
    Mimic.set_mimic_global()
    counter = :counters.new(1, [])

    stub(ReqLLM, :generate_text, fn model, context, _options ->
      last = List.last(Context.to_list(context))
      send(test, {:model, last})
      :counters.add(counter, 1, 1)
      id = "call-#{:counters.get(counter, 1)}"

      case step.(last) do
        {:hold, then} ->
          send(test, {:held, self()})

          receive do
            :release -> :ok
          after
            5_000 -> :ok
          end

          reply(model, context, id, then)

        other ->
          reply(model, context, id, other)
      end
    end)
  end

  defp reply(model, context, id, step) do
    case step do
      {:call, name, arguments} ->
        call = ToolCall.new(id, name, Jason.encode!(arguments))
        response(model, context, :tool_calls, Context.assistant("", tool_calls: [call]))

      {:say, text} ->
        response(model, context, :stop, Context.assistant(text))
    end
  end

  @doc "Returns the output of a tool result message as a map with string keys."
  def output(%{role: :tool, metadata: %{tool_output: output}}), do: output
  def output(_message), do: nil

  defp response(model, context, reason, message) do
    {:ok,
     %Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       finish_reason: reason,
       message: message
     }}
  end
end

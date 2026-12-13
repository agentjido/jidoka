defmodule JidokaTest.InferenceStream do
  @moduledoc false

  alias ReqLLM.{StreamChunk, StreamResponse, ToolCall}
  alias ReqLLM.StreamResponse.MetadataHandle

  def waiting(server), do: waiting(server, System.monotonic_time(:millisecond) + 15_000)

  defp waiting(server, deadline) do
    case Jido.AgentServer.status(server) do
      %{work_state: :waiting, waits: [wait]} ->
        wait

      status ->
        if System.monotonic_time(:millisecond) >= deadline,
          do: raise("Review did not resume: #{inspect(status)}")

        waiting(server, deadline)
    end
  end

  def install_connections! do
    work = "JIDOKA_TEST_WORK_5S4"
    other = "JIDOKA_TEST_PERSONAL_5S4"
    previous = for name <- [work, other], do: {name, System.get_env(name)}

    original =
      for name <- [:inference_bindings, :inference_connections],
          do: {name, Application.fetch_env(:jidoka, name)}

    ExUnit.Callbacks.on_exit(fn ->
      for {name, value} <- previous do
        if value, do: System.put_env(name, value), else: System.delete_env(name)
      end

      for {name, setting} <- original do
        case setting do
          {:ok, value} -> Application.put_env(:jidoka, name, value)
          :error -> Application.delete_env(:jidoka, name)
        end
      end
    end)

    System.put_env(work, "fixture-work")
    System.put_env(other, "fixture-personal")

    Application.put_env(:jidoka, :inference_bindings, %{
      "ai-session" => %{1 => {"work", 1}},
      "personal-agent" => %{1 => {"personal", 2}}
    })

    Application.put_env(:jidoka, :inference_connections, %{
      {"work", 1} => %{models: ["openai:gpt-5-mini"], api_key_env: work},
      {"personal", 2} => %{models: ["openai:gpt-5-mini"], api_key_env: other}
    })
  end

  def reply(model, context, reason, message) do
    content = for %{text: text} <- message.content, is_binary(text), do: StreamChunk.text(text)

    calls =
      for {call, index} <- Enum.with_index(message.tool_calls || []) do
        StreamChunk.tool_call(ToolCall.name(call), ToolCall.args_map(call), %{
          id: call.id,
          index: index
        })
      end

    response(model, context, content ++ calls, reason)
  end

  def response(model, context, chunks, reason \\ :stop) do
    {:ok, handle} = MetadataHandle.start_link(fn -> %{finish_reason: reason} end)

    {:ok,
     %StreamResponse{
       stream: chunks,
       model: ReqLLM.model!(model),
       context: context,
       metadata_handle: handle,
       cancel: fn -> :ok end
     }}
  end
end

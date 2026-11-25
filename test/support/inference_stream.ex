defmodule JidokaTest.InferenceStream do
  @moduledoc false

  alias ReqLLM.{StreamChunk, StreamResponse, ToolCall}
  alias ReqLLM.StreamResponse.MetadataHandle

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

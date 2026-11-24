defmodule JidokaTest.Load.OfflineModel do
  @moduledoc false

  alias JidokaTest.Load.Payload

  def generate_text(model, context, _options) do
    messages = ReqLLM.Context.to_list(context)
    user = messages |> Enum.reverse() |> Enum.find(&(&1.role == :user))
    input = Enum.map_join(user.content, & &1.text)

    {message, reason} =
      case List.last(messages).role do
        :user ->
          call = ReqLLM.ToolCall.new(Jido.Id.uuid7(), "load_tool", Jason.encode!(%{input: input}))
          {ReqLLM.Context.assistant("", tool_calls: [call]), :tool_calls}

        :tool ->
          {ReqLLM.Context.assistant(Payload.reply(input)), :stop}
      end

    {:ok,
     %ReqLLM.Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       finish_reason: reason,
       message: message
     }}
  end
end

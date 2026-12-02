defmodule Jidoka.Inference.Harness do
  @moduledoc """
  Answers text requests with a coding-agent CLI through Jido Harness.

  Each request is one Harness run. The run receives the conversation as one
  prompt and runs in an empty directory. Harness denies the CLI's own
  approval requests. The CLI cannot call Jidoka tools directly, so this module
  describes the request's tools in the prompt and reads a JSON reply as tool
  calls. Jidoka then runs those tools under its own limits and grants.
  """

  alias ReqLLM.{Context, Message, Response, StreamChunk, StreamResponse, ToolCall}
  alias ReqLLM.Message.ContentPart
  alias ReqLLM.StreamResponse.MetadataHandle

  @providers %{claude_code: :claude, codex: :codex}
  @model_id "default"
  @runtime_timeout_ms 120_000

  @doc "Returns the model references for the Harness providers that are ready."
  def references(harnesses) do
    ready = for %{id: id, ready: true} <- harnesses, do: id
    for {provider, harness} <- @providers, harness in ready, do: {provider, @model_id}
  end

  @doc "Returns true when the model provider is a Harness coding-agent CLI."
  def provider?(provider) when is_atom(provider), do: Map.has_key?(@providers, provider)
  def provider?(_provider), do: false

  @doc "Returns true when the model runs through Harness."
  def model?(model), do: match?({:ok, _provider}, provider(model))

  @doc "Runs one text request and returns a ReqLLM response."
  def generate_text(model, messages, opts) do
    with {:ok, provider} <- provider(model),
         {:ok, context} <- Context.normalize(messages),
         {:ok, text} <- run(provider, prompt(context, Keyword.get(opts, :tools, [])), opts) do
      {:ok, response(provider, context, text, Keyword.get(opts, :tools, []))}
    end
  end

  @doc "Runs one text request and returns the reply as a finished stream."
  def stream_text(model, messages, opts) do
    with {:ok, response} <- generate_text(model, messages, opts) do
      message = response.message
      text = for %{type: :text, text: text} <- message.content, do: StreamChunk.text(text)

      calls =
        for {call, index} <- Enum.with_index(message.tool_calls || []) do
          StreamChunk.tool_call(ToolCall.name(call), ToolCall.args_map(call), %{
            id: call.id,
            index: index
          })
        end

      reason = response.finish_reason
      {:ok, handle} = MetadataHandle.start_link(fn -> %{finish_reason: reason} end)

      {:ok,
       %StreamResponse{
         stream: text ++ calls,
         model: ReqLLM.model!(response.model),
         context: response.context,
         metadata_handle: handle,
         cancel: fn -> :ok end
       }}
    end
  end

  defp provider(model) do
    case ReqLLM.model(model) do
      {:ok, %{provider: provider}} when is_map_key(@providers, provider) -> {:ok, provider}
      _other -> {:error, :not_a_harness_model}
    end
  end

  defp run(provider, prompt, opts) do
    runner = Keyword.get(opts, :harness_run, &Jido.Harness.run/3)
    timeout = Keyword.get(opts, :receive_timeout, @runtime_timeout_ms)

    options =
      [cwd: workspace(), runtime_timeout_ms: timeout, await_timeout: timeout + 5_000] ++
        if(provider == :codex, do: [sandbox_mode: :read_only], else: [])

    case runner.(Map.fetch!(@providers, provider), prompt, options) do
      {:ok, %{status: :completed, text: text}} when is_binary(text) and text != "" ->
        reply(text)

      {:ok, %{error: %{message: message}}} when is_binary(message) ->
        {:error, {:harness, message}}

      {:ok, _result} ->
        {:error, {:harness, "The CLI returned no reply."}}

      {:error, %{message: message}} when is_binary(message) ->
        {:error, {:harness, message}}

      {:error, _reason} ->
        {:error, {:harness, "The CLI run did not start."}}
    end
  end

  # A CLI can print a provider error as its reply and still report a
  # completed run. A line that is a JSON error object marks that reply as failed.
  defp reply(text) do
    error =
      text
      |> String.split("\n", trim: true)
      |> Enum.find_value(fn line ->
        case Jason.decode(String.trim(line)) do
          {:ok, %{"type" => "error", "error" => %{"message" => message}}}
          when is_binary(message) ->
            message

          {:ok, %{"type" => "error"}} ->
            "The CLI reported a provider error."

          _other ->
            nil
        end
      end)

    if error, do: {:error, {:harness, error}}, else: {:ok, text}
  end

  defp workspace do
    path = Path.join(System.tmp_dir!(), "jidoka-harness")
    File.mkdir_p!(path)
    path
  end

  defp prompt(%Context{messages: messages}, tools) do
    system = for %Message{role: :system} = message <- messages, do: text(message)
    turns = for %Message{role: role} = message <- messages, role != :system, do: turn(message)

    [
      "You answer one request for another program. Do not read or change files, run commands, " <>
        "or use your own tools. Reply only with the answer.",
      tool_instructions(tools),
      section("Instructions", Enum.join(system, "\n\n")),
      section("Conversation", Enum.join(turns, "\n\n")),
      "Write the next assistant reply."
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  defp tool_instructions([]), do: nil

  defp tool_instructions(tools) do
    schemas = Enum.map(tools, &ReqLLM.Tool.to_json_schema/1)

    """
    The program can run these tools for you:

    #{Jason.encode!(schemas, pretty: true)}

    To run tools, reply with only this JSON object and no other text:
    {"tool_calls": [{"name": "tool_name", "arguments": {}}]}
    The results arrive in the conversation as tool messages. When you have what you need, \
    reply with the final answer as plain text.\
    """
  end

  defp section(_title, ""), do: nil
  defp section(title, body), do: "## " <> title <> "\n\n" <> body

  defp turn(%Message{role: :assistant, tool_calls: [_ | _] = calls} = message) do
    request = %{
      "tool_calls" =>
        Enum.map(calls, &%{"name" => ToolCall.name(&1), "arguments" => ToolCall.args_map(&1)})
    }

    "assistant: " <> String.trim(text(message) <> "\n" <> Jason.encode!(request))
  end

  defp turn(%Message{role: :tool, name: name} = message),
    do: "tool #{name || "result"}: " <> text(message)

  defp turn(%Message{role: role} = message), do: "#{role}: " <> text(message)

  defp text(%Message{content: content}) when is_list(content) do
    content
    |> Enum.flat_map(fn
      %ContentPart{type: :text, text: text} when is_binary(text) -> [text]
      _part -> []
    end)
    |> Enum.join("\n")
  end

  defp text(%Message{content: content}) when is_binary(content), do: content
  defp text(_message), do: ""

  defp response(provider, context, text, tools) do
    {message, reason} =
      case tool_calls(text, tools) do
        [] -> {Context.assistant(String.trim(text)), :stop}
        calls -> {Context.assistant("", tool_calls: calls), :tool_calls}
      end

    %Response{
      id: "harness_" <> Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false),
      model: LLMDB.format({provider, @model_id}),
      context: Context.append(context, message),
      message: message,
      usage: %{input_tokens: 0, output_tokens: 0, total_tokens: 0},
      finish_reason: reason
    }
  end

  defp tool_calls(_text, []), do: []

  defp tool_calls(text, tools) do
    names = MapSet.new(tools, & &1.name)

    with {:ok, %{"tool_calls" => [_ | _] = calls}} <- Jason.decode(json_text(text)),
         true <- Enum.all?(calls, &valid_call?(&1, names)) do
      for call <- calls do
        ToolCall.new(
          "call_" <> Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false),
          call["name"],
          Jason.encode!(Map.get(call, "arguments", %{}))
        )
      end
    else
      _other -> []
    end
  end

  defp valid_call?(%{"name" => name} = call, names) when is_binary(name),
    do: MapSet.member?(names, name) and is_map(Map.get(call, "arguments", %{}))

  defp valid_call?(_call, _names), do: false

  defp json_text(text) do
    text = String.trim(text)

    case Regex.run(~r/\A```(?:json)?\s*(.*?)\s*```\z/s, text) do
      [_all, inner] -> inner
      nil -> text
    end
  end
end

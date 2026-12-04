defmodule Jidoka.Inference.HarnessTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Inference.{Assessor, Client, Harness}
  alias ReqLLM.{Context, ToolCall}

  test "only ready Claude Code and Codex harnesses become models" do
    harnesses = [
      %{id: :claude, installed: true, ready: true},
      %{id: :codex, installed: true, ready: false},
      %{id: :gemini, installed: true, ready: true}
    ]

    assert Harness.references(harnesses) == [{:claude_code, "default"}]
    assert Harness.model?("claude_code:default")
    assert Harness.model?("codex:default")
    refute Harness.model?("openai:gpt-5-mini")
  end

  test "a text request runs one Harness prompt and returns the reply" do
    test = self()

    run = fn provider, prompt, options ->
      send(test, {:run, provider, prompt, options})
      {:ok, %{status: :completed, text: " harness-ready \n"}}
    end

    context = Context.new([Context.system("Be brief."), Context.user("Say ready.")])

    assert {:ok, response} =
             Client.generate_text("codex:default", context, harness_run: run)

    assert ReqLLM.Response.text(response) == "harness-ready"
    assert response.finish_reason == :stop
    assert response.model == "codex:default"

    assert_received {:run, :codex, prompt, options}
    assert prompt =~ "Be brief."
    assert prompt =~ "user: Say ready."
    refute prompt =~ "tool_calls"
    assert options[:sandbox_mode] == :read_only
    assert File.dir?(options[:cwd])

    assert {:ok, stream} = Client.stream_text("codex:default", context, harness_run: run)
    assert {:ok, streamed} = ReqLLM.StreamResponse.process_stream(stream)
    assert ReqLLM.Response.text(streamed) == "harness-ready"
  end

  test "a JSON reply becomes tool calls and results return in the next prompt" do
    test = self()

    run = fn :claude, prompt, _options ->
      send(test, {:prompt, prompt})

      {:ok,
       %{
         status: :completed,
         text:
           ~s(```json\n{"tool_calls":[{"name":"run_lua","arguments":{"script":"return 1"}}]}\n```)
       }}
    end

    opts = [harness_run: run, tools: [tool()]]

    assert {:ok, response} =
             Harness.generate_text("claude_code:default", "Count the agents.", opts)

    assert response.finish_reason == :tool_calls
    assert [call] = response.message.tool_calls
    assert ToolCall.name(call) == "run_lua"
    assert ToolCall.args_map(call) == %{"script" => "return 1"}
    assert_received {:prompt, prompt}
    assert prompt =~ ~s("name": "run_lua")

    context = Context.append(response.context, Context.tool_result(call.id, "run_lua", "1"))
    assert {:ok, _response} = Harness.generate_text("claude_code:default", context, opts)
    assert_received {:prompt, prompt}

    assert prompt =~
             ~s(assistant: {"tool_calls":[{"arguments":{"script":"return 1"},"name":"run_lua"}]})

    assert prompt =~ "tool run_lua: 1"

    assert {:ok, stream} = Harness.stream_text("claude_code:default", "Count.", opts)
    assert {:ok, materialized} = ReqLLM.StreamResponse.process_stream(stream)
    assert ReqLLM.Response.classify(materialized).type == :tool_calls
  end

  test "a reply that names an unknown tool stays text" do
    run = fn _provider, _prompt, _options ->
      {:ok, %{status: :completed, text: ~s({"tool_calls":[{"name":"shell","arguments":{}}]})}}
    end

    assert {:ok, %{finish_reason: :stop, message: %{tool_calls: calls}}} =
             Harness.generate_text("codex:default", "Hi", harness_run: run, tools: [tool()])

    assert calls in [nil, []]
  end

  test "a failed run returns its message" do
    run = fn _provider, _prompt, _options ->
      {:ok, %{status: :failed, text: "", error: %{message: "provider run failed"}}}
    end

    assert {:error, {:harness, "provider run failed"}} =
             Harness.generate_text("codex:default", "Hi", harness_run: run)
  end

  test "a provider error printed as the reply fails the request" do
    run = fn _provider, _prompt, _options ->
      {:ok,
       %{
         status: :completed,
         text:
           "Warning: fallback metadata.\n\n" <>
             ~s({"type":"error","status":400,"error":{"message":"The model is not supported."}}\n)
       }}
    end

    assert {:error, {:harness, "The model is not supported."}} =
             Harness.generate_text("codex:default", "Hi", harness_run: run)
  end

  test "the Harness reports a stable error when the CLI cannot provide a reply" do
    for {outcome, message} <- [
          {{:ok, %{status: :completed, text: ""}}, "The CLI returned no reply."},
          {{:ok, %{status: :completed, text: ~s({"type":"error"})}},
           "The CLI reported a provider error."},
          {{:error, %{message: "CLI unavailable"}}, "CLI unavailable"},
          {{:error, :enoent}, "The CLI run did not start."}
        ] do
      run = fn :codex, _prompt, _options -> outcome end

      assert {:error, {:harness, ^message}} =
               Harness.generate_text("codex:default", "Hi", harness_run: run)
    end
  end

  describe "default model" do
    test "a saved key comes before preferred providers, local servers and Agent CLIs" do
      assert %{model: "mistral:mistral-small-latest", reason: :saved_key} =
               recommend(%{mistral: :stored, openai: :environment}, [:claude])

      assert %{provider: "anthropic", reason: :preferred_provider} =
               recommend(%{openai: :environment, anthropic: :environment}, [:claude])

      assert %{model: "claude_code:default", source: :harness, reason: :agent_cli} =
               recommend(%{mistral: :environment}, [:claude])

      assert %{provider: "mistral", reason: :catalog_order} =
               recommend(%{mistral: :environment}, [])
    end

    test "a preferred provider gives its newest model" do
      %{model: model} = recommend(%{openai: :environment}, [])
      {:ok, chosen} = LLMDB.model(model)

      newest =
        ["openai:gpt-4o-mini", "openai:gpt-5-mini"]
        |> Enum.map(fn id -> LLMDB.model(id) |> elem(1) end)
        |> Enum.max_by(& &1.release_date)

      assert chosen.id == newest.id
    end
  end

  defp tool do
    ReqLLM.Tool.new!(
      name: "run_lua",
      description: "Runs a Lua script.",
      parameter_schema: [script: [type: :string, required: true]],
      callback: fn _args -> {:ok, "ok"} end
    )
  end

  defp recommend(sources, ready) do
    models =
      ["mistral:mistral-small-latest", "openai:gpt-4o-mini", "openai:gpt-5-mini"] ++
        if(Map.has_key?(sources, :anthropic), do: ["anthropic:claude-haiku-4-5"], else: [])

    scan = %{
      harnesses: Enum.map(ready, &%{id: &1, name: "CLI", installed: true, ready: true}),
      local_llms: []
    }

    available =
      Enum.filter(models, &Map.has_key?(sources, &1 |> LLMDB.parse() |> elem(1) |> elem(0)))

    Assessor.assess(scan,
      available_models: fn _opts -> available end,
      provider_sources: sources,
      settings: %{}
    ).recommendation
  end
end

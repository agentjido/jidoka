defmodule Jidoka.Agents.BuilderAcpTest do
  @moduledoc """
  The Builder's work through the ACP bridge's work mode and real Link calls.
  """

  use Jidoka.StorageCase, async: false

  alias Arbor.ACP.Agent
  alias JidokaLink.ACP.WorkHandler
  alias JidokaTest.{BuilderHost, BuilderScript}

  @source "defmodule Answer do\n  def value, do: 41\nend\n"
  @prompt [%{"type" => "text", "text" => "Make the answer 42."}]

  setup do
    BuilderHost.start!()
    start_supervised!(Jidoka.Runtime.headless_task_child())
    tasks = start_supervised!(Task.Supervisor)
    realm = BuilderHost.create_realm!(%{"lib/answer.ex" => @source})
    owner = create_test_owner!()

    assert {:ok, %{agent_id: agent}} =
             Jidoka.create_agent_instance("builder", "acp:#{System.unique_integer([:positive])}",
               definition_version: 1,
               state: %{workspace: %{realm_id: realm}}
             )

    BuilderScript.install(fn message ->
      case BuilderScript.output(message) do
        nil ->
          {:call, "read", %{path: "lib/answer.ex"}}

        %{"revision" => revision, "content" => _content} ->
          {:call, "edit",
           %{path: "lib/answer.ex", revision: revision, old_text: "41", new_text: "42"}}

        %{"operation" => "replace_text"} ->
          {:say, "The answer is now 42."}

        _denied ->
          {:say, "The edit was not made."}
      end
    end)

    grants =
      Enum.map(~w(work.submit work.get work.cancel), &{&1, agent}) ++
        Enum.map(~w(decisions.list decisions.get decisions.answer), &{&1, owner.id})

    context = %{principal: {:human, owner.id}, grants: MapSet.new(grants)}
    request = &JidokaLink.handle(context, &1)

    assert {:ok, state} =
             WorkHandler.init(agent_id: agent, request: request, tasks: tasks, poll_ms: 20)

    test = self()

    Mimic.stub(Agent, :agent_message, fn ^test, session, text ->
      send(test, {:message, session, text})
    end)

    Mimic.stub(Agent, :finish_prompt, fn ^test, id, reason ->
      send(test, {:finished, id, reason})
    end)

    %{state: state, realm: realm, acp: %{agent: test, prompt_id: "prompt-1"}}
  end

  test "asks the client to approve the edit and reports the result", ctx do
    %{state: state, realm: realm, acp: acp} = ctx
    test = self()

    Mimic.stub(Agent, :request_permission, fn ^test, session, call, options, _opts ->
      send(test, {:permission, session, call, options, BuilderHost.file(realm, "lib/answer.ex")})
      {:ok, %{"outcome" => %{"outcome" => "selected", "optionId" => "approve"}}}
    end)

    assert {:ok, session, state} = WorkHandler.handle_new_session(%{}, acp, state)
    assert {:noreply, _state} = WorkHandler.handle_prompt(session, @prompt, acp, state)

    assert_receive {:permission, ^session, call, options, before}, 5_000
    assert before == @source

    assert %{
             "title" => "Approve edit of lib/answer.ex?",
             "kind" => "edit",
             "locations" => [%{"path" => "lib/answer.ex"}],
             "rawInput" => %{"old_text" => "41", "new_text" => "42"}
           } = call

    assert [
             %{"optionId" => "approve", "kind" => "allow_once"},
             %{"optionId" => "deny", "kind" => "reject_once"}
           ] = options

    assert_receive {:message, ^session, "The answer is now 42."}, 5_000
    assert_receive {:finished, "prompt-1", "end_turn"}
    assert BuilderHost.file(realm, "lib/answer.ex") =~ "do: 42"
  end

  test "a rejection leaves the file and the Agent reports it", ctx do
    %{state: state, realm: realm, acp: acp} = ctx

    Mimic.stub(Agent, :request_permission, fn _agent, _session, _call, _options, _opts ->
      {:ok, %{"outcome" => %{"outcome" => "selected", "optionId" => "deny"}}}
    end)

    assert {:ok, session, state} = WorkHandler.handle_new_session(%{}, acp, state)
    assert {:noreply, _state} = WorkHandler.handle_prompt(session, @prompt, acp, state)

    assert_receive {:message, ^session, "The edit was not made."}, 5_000
    assert_receive {:finished, "prompt-1", "end_turn"}
    assert BuilderHost.file(realm, "lib/answer.ex") == @source
  end

  test "a dismissed request and a client cancel both stop the work", ctx do
    %{state: state, realm: realm, acp: acp} = ctx
    test = self()

    Mimic.stub(Agent, :request_permission, fn _agent, _session, _call, _options, _opts ->
      {:ok, %{"outcome" => %{"outcome" => "cancelled"}}}
    end)

    assert {:ok, session, state} = WorkHandler.handle_new_session(%{}, acp, state)
    assert {:noreply, _state} = WorkHandler.handle_prompt(session, @prompt, acp, state)
    assert_receive {:finished, "prompt-1", "cancelled"}, 5_000

    # The client cancels while its own permission request is open.
    Mimic.stub(Agent, :request_permission, fn _agent, _session, _call, _options, _opts ->
      send(test, {:asked, self()})

      receive do
        :answer -> {:error, :cancelled}
      end
    end)

    second = %{acp | prompt_id: "prompt-2"}
    assert {:noreply, state} = WorkHandler.handle_prompt(session, @prompt, second, state)
    assert_receive {:asked, asker}, 5_000
    assert {:noreply, _state} = WorkHandler.handle_cancel(session, second, state)
    send(asker, :answer)

    assert_receive {:finished, "prompt-2", "cancelled"}, 5_000
    assert BuilderHost.file(realm, "lib/answer.ex") == @source
    refute_received {:message, _session, _text}
  end

  test "rejects an unknown session and input that is not text", %{state: state, acp: acp} do
    assert {:error, %{"code" => -32_602}, ^state} =
             WorkHandler.handle_new_session(%{"mcpServers" => [%{}]}, acp, state)

    assert {:error, %{"message" => "Unknown session"}, ^state} =
             WorkHandler.handle_prompt("unknown", @prompt, acp, state)

    assert {:ok, session, state} = WorkHandler.handle_new_session(%{}, acp, state)

    assert {:error, %{"message" => "Only text prompts are supported"}, ^state} =
             WorkHandler.handle_prompt(session, [%{"type" => "image"}], acp, state)

    assert {:noreply, ^state} = WorkHandler.handle_cancel(session, acp, state)
  end
end

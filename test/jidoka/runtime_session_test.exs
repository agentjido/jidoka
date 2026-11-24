defmodule Jidoka.RuntimeSessionTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  alias Jido.{Session, Signal, Thread}
  alias Jido.AgentServer.TurnResult
  alias Jidoka.Runtime
  alias JidokaTest.DefinitionFixtures

  setup %{mode: mode, agent_id: agent_id} do
    start_supervised!(Jidoka.Jido)
    configure_fixture(mode)

    template = %{"id" => "fixture/" <> agent_id, "vsn" => 1}
    document = DefinitionFixtures.document(agent_id, "Runtime Session", template)
    assert {:ok, %{id: id, definition_version: 1}} = Jidoka.create_agent(document)

    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, id)
    {:ok, id: id, address: address}
  end

  for {mode, agent_id} <- [action: "action-session", ai: "ai-session"] do
    @tag mode: mode, agent_id: agent_id
    test "runs one Turn for #{agent_id}", %{mode: mode, id: id, address: address} do
      start_fixture_agent(id, address)
      session = Session.new()
      session_id = session.id
      signal = request(mode, "Hello")
      turn_id = signal.id

      assert {:ok,
              %{
                turn: %TurnResult{
                  turn_id: ^turn_id,
                  agent_address: ^address,
                  status: :committed,
                  reply: %Signal{data: reply}
                },
                session: %Session{id: ^session_id, status: :open}
              }} = Runtime.run_turn(id, session, signal)

      assert field(reply, :output) == "Saw: Hello"
    end

    @tag mode: mode, agent_id: agent_id
    test "saves and closes a Session for #{agent_id} and reads it after restart", %{
      mode: mode,
      id: id,
      address: address
    } do
      session = Session.new()
      session_id = session.id
      thread_id = session.thread.id
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

      assert {:ok, %Session{id: ^session_id, status: :closed, thread: %Thread{id: ^thread_id}}} =
               Runtime.run_session(id, session, request(mode, "Hello"))

      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
      assert :ok = stop_supervised(Jidoka.Jido)
      start_supervised!(Jidoka.Jido)

      assert {:ok,
              %Session{id: ^session_id, status: :closed, thread: %Thread{id: ^thread_id}} = saved} =
               Runtime.get_session(session_id)

      assert messages(mode, saved) == [{"user", "Hello"}, {"assistant", "Saw: Hello"}]
      assert Jido.resident_agent_count(Jidoka.Jido) == 0
    end

    @tag mode: mode, agent_id: agent_id
    test "resumes an open Session for #{agent_id} after passivation", %{
      mode: mode,
      id: id,
      address: address
    } do
      start_fixture_agent(id, address)
      session = Session.new()
      session_id = session.id
      thread_id = session.thread.id

      assert {:ok, %{session: %Session{id: ^session_id, status: :open} = first}} =
               Runtime.run_turn(id, session, request(mode, "First"))

      assert {:ok, worker} = Jido.resolve_agent(Jidoka.Jido, address)
      assert :ok = Jido.stop_agent(Jidoka.Jido, worker)
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
      assert {:ok, %Session{} = reloaded} = Runtime.get_session(session_id)
      assert reloaded == first
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

      assert {:ok,
              %{
                session:
                  %Session{id: ^session_id, status: :open, thread: %Thread{id: ^thread_id}} =
                    resumed
              }} =
               Runtime.run_turn(id, reloaded, request(mode, "Second"))

      assert messages(mode, resumed) == [
               {"user", "First"},
               {"assistant", "Saw: First"},
               {"user", "Second"},
               {"assistant", "Saw: First | Second"}
             ]

      assert {:ok, ^resumed} = Runtime.get_session(session_id)
    end

    @tag mode: mode, agent_id: agent_id
    test "isolates two Sessions for #{agent_id}", %{mode: mode, id: id, address: address} do
      start_fixture_agent(id, address)
      first = Session.new()
      second = Session.new()
      second_id = second.id

      assert {:ok, %{session: %Session{} = first}} =
               Runtime.run_turn(id, first, request(mode, "Apple"))

      assert {:ok, %{session: %Session{id: ^second_id} = second}} =
               Runtime.run_turn(id, second, request(mode, "Banana"))

      assert {:ok, %{session: %Session{} = updated}} =
               Runtime.run_turn(id, first, request(mode, "Follow-up"))

      assert messages(mode, updated) == [
               {"user", "Apple"},
               {"assistant", "Saw: Apple"},
               {"user", "Follow-up"},
               {"assistant", "Saw: Apple | Follow-up"}
             ]

      assert {:ok, ^second} = Runtime.get_session(second_id)
      assert messages(mode, second) == [{"user", "Banana"}, {"assistant", "Saw: Banana"}]
    end

    @tag mode: mode, agent_id: agent_id
    test "rejects input to a closed Session for #{agent_id} while the Agent is cold", %{
      mode: mode,
      id: id,
      address: address
    } do
      create_fixture_checkpoint(id, address)
      closed = Session.new() |> Session.close()
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)

      assert {:error, :session_closed} =
               Runtime.run_turn(id, closed, request(mode, "Late"))

      assert Jido.resident_agent_count(Jidoka.Jido) == 0
    end
  end

  @tag mode: :action, agent_id: "action-session"
  test "saves the full Session when an Action Turn runs without history", %{id: id} do
    assert {:ok, %{session: first}} =
             Runtime.run_turn(id, Session.new(), request(:action, "First"))

    assert {:ok, %{session: second, turn: %TurnResult{reply: %Signal{data: reply}}}} =
             Runtime.run_turn(id, first, request(:action, "Second"), action_history: :none)

    assert field(reply, :output) == "Saw: Second"
    assert {:ok, ^second} = Runtime.get_session(second.id)

    assert messages(:action, second) == [
             {"user", "First"},
             {"assistant", "Saw: First"},
             {"user", "Second"},
             {"assistant", "Saw: Second"}
           ]
  end

  @tag mode: :action, agent_id: "action-session"
  test "rejects a saved Turn ID before activating the Agent again", %{id: id, address: address} do
    signal = request(:action, "First")
    assert {:ok, %{session: saved}} = Runtime.run_turn(id, Session.new(), signal)
    assert {:ok, worker} = Jido.resolve_agent(Jidoka.Jido, address)
    assert :ok = Jido.stop_agent(Jidoka.Jido, worker)

    assert {:error, :session_turn_conflict} = Runtime.run_turn(id, saved, signal)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, address)
    assert {:ok, ^saved} = Runtime.get_session(saved.id)
  end

  defp start_fixture_agent(id, address) do
    create_fixture_checkpoint(id, address)
    assert {:ok, worker} = Jido.activate_agent(Jidoka.Jido, address)
    assert :ok = Jido.AgentServer.await_ready(worker)
  end

  defp create_fixture_checkpoint(id, address) do
    assert {:ok, definition} = Jidoka.Agents.load_definition(id, 1)
    definition = %{definition | module: definition.module || Jido.Agent}
    assert {:ok, ^address} = Jido.create_agent(Jidoka.Jido, address, definition)
  end

  defp configure_fixture(:action), do: :ok

  defp configure_fixture(:ai) do
    Mimic.set_mimic_global()

    stub(ReqLLM, :generate_text, fn model, context, _options ->
      inputs =
        for %{role: :user, content: content} <- context.messages do
          Enum.map_join(content, & &1.text)
        end

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("Saw: " <> Enum.join(inputs, " | "))
       }}
    end)
  end

  defp request(:action, text),
    do: Signal.new!("fixture.session.request", %{input: text}, source: "/fixture")

  defp request(:ai, text),
    do: Signal.new!("jido.ai.request", %{input: text, stream: false}, source: "/fixture")

  defp messages(:action, %Session{thread: thread}) do
    Enum.map(Thread.filter_by_kind(thread, :message), fn entry ->
      {entry.payload["role"], entry.payload["text"]}
    end)
  end

  defp messages(:ai, %Session{thread: thread}) do
    Enum.map(Thread.filter_by_kind(thread, :ai_message), fn entry ->
      {entry.payload["role"], message_text(entry.payload["content"])}
    end)
  end

  defp message_text(text) when is_binary(text), do: text
  defp message_text(parts) when is_list(parts), do: Enum.map_join(parts, & &1["text"])

  defp field(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
end

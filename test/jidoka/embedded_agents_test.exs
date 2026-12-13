defmodule Jidoka.EmbeddedAgentsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents.{Declarations, Store}
  alias Jidoka.Runtime
  alias JidokaTest.Agents.ActionSessionAgent
  alias JidokaTest.{DefinitionFixtures, EmbeddedRuntime}

  @maintainer "embedded-maintainer"
  @scout "embedded-scout"

  test "starts AI telemetry before Jido unless the host owns the service" do
    previous = Application.fetch_env!(:jidoka, :jido_enabled)
    on_exit(fn -> Application.put_env(:jidoka, :jido_enabled, previous) end)
    Application.put_env(:jidoka, :jido_enabled, true)

    children = Jidoka.Supervisor.children()

    assert [Jido.Telemetry.AI, Jidoka.Jido | _] =
             Enum.drop_while(children, &(&1 != Jido.Telemetry.AI))

    assert Jidoka.Supervisor.children(ai_telemetry: :host) ==
             List.delete(children, Jido.Telemetry.AI)
  end

  test "declares an OTP supervisor child and saves definitions in an empty database" do
    assert %{id: EmbeddedRuntime, start: {EmbeddedRuntime, :start_link, [[]]}, type: :supervisor} =
             Supervisor.child_spec(EmbeddedRuntime, [])

    assert {:ok, []} = Jidoka.list_agent_definitions()
    start_declarations()

    assert {:ok, [maintainer, scout]} = Jidoka.list_agent_definitions()
    assert %{code_owner: "fixture_host", id: @maintainer, stream_version: 1} = maintainer
    assert %{code_owner: "fixture_host", id: @scout, stream_version: 1} = scout

    reference = get_in(maintainer.document, ~w(definition definition module id))
    assert reference == "Elixir.JidokaTest.Agents.ActionSessionAgent"

    assert {:error, :code_owned_agent} = Jidoka.create_agent(maintainer.document)

    assert {:error, :code_owned_agent} =
             Jidoka.revise_agent(@maintainer, maintainer.document, expected_stream_version: 1)

    assert {:error, :code_owned_agent} =
             Jidoka.restore_agent(@maintainer, 1, expected_stream_version: 1)

    assert {:error, :code_owned_agent} =
             Jidoka.preview_agent_definition({:edit, @maintainer, %{"name" => "Edited"}})

    assert :ok = stop_supervised(Declarations)
    assert {:error, :code_agent_not_declared} = Jidoka.Agents.runtime_revision(@maintainer)
    start_declarations()
    assert {:ok, [^maintainer]} = Jidoka.agent_definition_history(@maintainer)
  end

  test "adopts an equivalent legacy definition and keeps its checkpoint and headless trace" do
    start_supervised!(Jidoka.Jido)
    assert {:ok, original} = Jidoka.create_agent(legacy_document("Legacy Maintainer"))

    first = request("First")

    assert {:ok, %{"session_id" => session_id} = outcome} =
             Runtime.run_headless(@maintainer, first)

    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, @maintainer)

    start_declarations()

    assert {:ok, [^original, declared]} = Jidoka.agent_definition_history(@maintainer)
    assert %{code_owner: "fixture_host", definition_version: 2} = declared
    assert declared.document["name"] == "Legacy Maintainer"

    assert {:error, :code_agent_revision_not_current} =
             Jidoka.activate_agent(@maintainer, definition_version: 1)

    assert {:ok, ^outcome} = Runtime.run_headless(@maintainer, first)
    assert {:ok, %{entries: [_ | _]}} = Runtime.headless_trace(@maintainer, session_id)
    assert {:ok, %{"status" => "completed"}} = Runtime.run_headless(@maintainer, request("Next"))
    assert {:ok, ^address} = Jido.agent_address(Jidoka.Jido, @maintainer)

    assert {:ok, %{definition_version: 2}} = Jidoka.agent_runtime_status(@maintainer)
  end

  test "rejects a different stored definition without saving other declarations" do
    document = DefinitionFixtures.document(@maintainer, "Studio Agent")
    assert {:ok, original} = Jidoka.create_agent(document)

    assert {:error,
            {:agent_declaration_failed, @maintainer,
             {:agent_declaration_conflict, :studio, 1, {:different_definition, [_ | _]}}}} =
             start_supervised({Declarations, {EmbeddedRuntime, :fixture_host}})
             |> child_start_error()

    assert {:ok, [^original]} = Jidoka.list_agent_definitions()
  end

  test "keeps an ID reserved for the owning OTP application" do
    start_declarations()
    assert :ok = stop_supervised(Declarations)

    assert {:error,
            {:agent_declaration_failed, _id,
             {:agent_declaration_conflict, "fixture_host", 1, :different_code_owner}}} =
             start_supervised({Declarations, {EmbeddedRuntime, :other_host}})
             |> child_start_error()
  end

  test "saves a new revision when the owning application changes the definition" do
    document = legacy_document("Previous version")
    document = put_in(document, ~w(definition definition name), "Previous version")
    archived = put_in(document, ~w(definition definition module id), "fixture/retired-agent-ref")

    assert :ok =
             Store.write_declarations("fixture_host", [
               {@maintainer, 1, archived, ActionSessionAgent}
             ])

    start_supervised!(Jidoka.Jido)

    previous_definition = %{Jido.Agent.definition(ActionSessionAgent) | name: "Previous version"}
    metadata = Map.put(previous_definition.metadata, "jidoka_runtime_definition_version", 1)
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, @maintainer)

    assert {:ok, ^address} =
             Jido.create_agent(Jidoka.Jido, address, %{previous_definition | metadata: metadata})

    start_declarations()

    assert {:ok, [%{document: ^archived}, current]} = Jidoka.agent_definition_history(@maintainer)
    assert current.definition_version == 2
    assert current.document["name"] == "action_session"

    signal = request("new code")
    assert {:ok, %{"output" => "Saw: new code"} = saved} = Jidoka.run(@maintainer, signal)
    assert {:ok, ^saved} = Jidoka.run(@maintainer, signal)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.activate_agent(@maintainer, definition_version: 2)
  end

  test "rejects an unrelated checkpoint with the same ID and revision number" do
    start_supervised!(Jidoka.Jido)
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, @maintainer)

    agent = Jido.Agent.definition(ActionSessionAgent)
    metadata = Map.put(agent.metadata, "jidoka_runtime_definition_version", 1)

    assert {:ok, ^address} =
             Jido.create_agent(Jidoka.Jido, address, %{
               agent
               | name: "Different",
                 metadata: metadata
             })

    start_declarations()

    assert {:error, {:code_agent_checkpoint_conflict, @maintainer, 1}} =
             Jidoka.activate_agent(@maintainer, definition_version: 1)
  end

  defp start_declarations, do: start_supervised!({Declarations, {EmbeddedRuntime, :fixture_host}})

  defp child_start_error({:error, {reason, _spec}}), do: {:error, reason}

  defp legacy_document(name) do
    DefinitionFixtures.document(@maintainer, name, %{"id" => "fixture/action-session", "vsn" => 1})
  end

  defp request(text) do
    Jido.Signal.new!("fixture.session.request", %{input: text}, source: "/fixture")
  end
end

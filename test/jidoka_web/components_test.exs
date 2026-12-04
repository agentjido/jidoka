defmodule JidokaWeb.ComponentsTest do
  use ExUnit.Case, async: true
  use Phoenix.Component

  import JidokaWeb.CoreComponents
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaWeb.AgentWorkbenchLive.Components
  alias JidokaWeb.Chat.{LuaCalls, OperatorWork}

  @moduletag :unit

  test "labels and populates form fields and hides errors for unused inputs" do
    form =
      to_form(
        %{
          "name" => "Scout",
          "enabled" => "true",
          "tags" => ["review"],
          "revision" => "2",
          "notes" => "First line\nSecond line",
          "_unused_notes" => ""
        },
        as: :agent,
        errors: [
          name: {"must have at least %{count} characters", [count: 6]},
          notes: {"is invalid", []}
        ]
      )

    document =
      (&editor/1)
      |> render_component(form: form)
      |> LazyHTML.from_fragment()

    assert exists?(document, ~s(input#agent_name.input-error[value="Scout"]))
    assert text(document, "label[for=agent_name] > span") == "Name"
    assert exists?(document, "label[for=agent_enabled] input[type=checkbox][checked]")
    assert exists?(document, "label[for=agent_enabled] input[type=hidden][value=false]")

    assert exists?(
             document,
             ~s(select#agent_tags[multiple][name="agent[tags][]"] option[value=review][selected])
           )

    assert exists?(document, "#agent_revision[type=hidden][value='2']")
    assert text(document, "#agent_notes") == "First line\nSecond line"
    assert text(document, ".text-error") == "must have at least 6 characters"
    refute exists?(document, "#agent_notes.textarea-error")
  end

  test "renders table actions and lets the header link and submit button keep their semantics" do
    document =
      (&agent_list/1)
      |> render_component(agents: [%{id: "scout", name: "Scout"}])
      |> LazyHTML.from_fragment()

    assert text(document, "header h1") == "Agents"
    assert exists?(document, "header a[href='/agents/new']")
    assert text(document, "#agents-table #agent-scout td[phx-click=show]") == "Scout"
    assert exists?(document, "#agent-scout button")
    assert text(document, ".list-row") =~ "1 saved Agent"
  end

  test "shows JSON as code and renders Workbench Markdown in its requested container" do
    json = ~s|{"name":"<Scout>"}|

    document =
      (&Components.json_panel/1)
      |> render_component(
        id: "definition",
        title: "Definition",
        description: "Current revision",
        source: "stored",
        json: json
      )
      |> LazyHTML.from_fragment()

    assert text(document, "#definition code") == json
    assert text(document, "#definition .badge") == "stored"
    refute exists?(document, "#definition code scout")

    for {bare, container} <- [{true, ".jidoka-markdown"}, {false, ".chat-bubble"}] do
      document =
        (&Components.markdown/1)
        |> render_component(content: "**Ready**", bare: bare)
        |> LazyHTML.from_fragment()

      assert text(document, container <> " strong") == "Ready"
    end
  end

  test "shows Operator test results with status, repair guidance and the original run link" do
    run = %{
      id: "current",
      agent_id: "scout",
      revision: 3,
      model: "model",
      input: "<input>",
      status: :running,
      rerun_of: nil
    }

    for {status, title} <- [
          running: "Test in progress",
          succeeded: "Test passed",
          failed: "Test failed",
          unknown: "Test outcome unknown"
        ] do
      document = test_result(%{run | status: status})

      assert text(document, ~s(article[data-status="#{status}"] h3)) == title
      assert text(document, "[data-test-field=input]") == "<input>"

      assert exists?(document, "#ask-operator-fix-current[phx-value-run=current]") ==
               (status == :failed)
    end

    for {stage, label, action} <- [
          {:inference, "Model request", "Check the model"},
          {:expectation, "Reply check", "Review the reply"},
          {:response, "Agent reply", "Check that the instructions"},
          {:runtime, "Agent runtime", nil},
          {:setup, "Test setup", nil}
        ] do
      failed =
        Map.merge(run, %{
          status: :failed,
          stage: stage,
          reason: "Cannot finish.",
          expectation: "Ready",
          output: "Pending",
          rerun_of: "previous"
        })

      document = test_result(failed)
      assert text(document, "dl div:first-child dt") == label
      reason = text(document, "dl div:first-child dd")
      assert reason =~ "Cannot finish."
      if action, do: assert(reason =~ action), else: assert(reason == "Cannot finish.")
      assert text(document, "[data-test-field=output]") == "Pending"
      assert exists?(document, "a[href='#operator-test-previous'][phx-value-id=previous]")
    end
  end

  test "shows the draft revision conflict and switches a rerun control to its saved result" do
    draft = %{
      id: "draft",
      version: 2,
      approved: false,
      approved_revision: nil,
      document: %{"id" => "scout", "name" => "Scout"},
      proposal: %{
        "base" => 1,
        "run_id" => "old",
        "rerun_id" => "new",
        "changes" => %{
          "prompt" => %{"before" => "Inspect", "after" => "Review"},
          "schedules" => %{"before" => [], "after" => [%{"name" => "daily"}]}
        }
      }
    }

    revision = %{definition_version: 2, stream_version: 2, live_revision: nil}

    document = draft_card(draft, revision, false)
    assert exists?(document, "#review-latest-agent-revision-draft[phx-value-version='2']")
    assert text(document, "#operator-live-revision-draft") == "Agent is inactive"
    assert text(document, "#agent-draft-draft h3") =~ "Instructions"
    assert text(document, "#agent-draft-draft dd") =~ "daily"

    approved = %{draft | approved: true, approved_revision: 3}
    document = draft_card(approved, %{revision | live_revision: 1}, false)
    assert exists?(document, "#operator-rerun-draft[phx-click=rerun-operator-test]")
    assert text(document, "#operator-live-revision-draft") == "Live revision 1"
    assert exists?(document, "#approved-agent-test-draft[href='/tools/agents/scout?view=tests']")

    document = draft_card(approved, revision, true)

    assert exists?(
             document,
             "#operator-rerun-draft[phx-click=open-operator-test-result][phx-value-id=new]"
           )

    assert text(document, "#operator-rerun-draft") == "View rerun result"
  end

  test "shows empty and unavailable Lua inspections distinctly and escapes saved call details" do
    empty =
      render_component(&LuaCalls.panel/1, inspection: %{calls: []}) |> LazyHTML.from_fragment()

    assert text(empty, ".chat-lua-empty") == "No Lua calls saved for this message."

    denied =
      render_component(&LuaCalls.panel/1, inspection: %{calls: [], unavailable?: true})
      |> LazyHTML.from_fragment()

    assert text(denied, ".chat-lua-empty") == "Could not load Lua calls."

    calls = [
      %{status: :running, script: "return <input>"},
      %{status: :ok, duration_ms: 8, output: "ready"},
      %{status: :error, error: "denied"},
      %{status: :interrupted}
    ]

    document =
      render_component(&LuaCalls.panel/1, inspection: %{calls: calls, message_id: "result"})
      |> LazyHTML.from_fragment()

    assert Enum.map(LazyHTML.query(document, "summary [role=status]"), &LazyHTML.text/1) ==
             ["Running", "Completed", "Failed", "Interrupted"]

    assert text(document, "#chat-lua-result-1 .chat-lua-script") == "return <input>"
    refute exists?(document, "#chat-lua-result-1 input")
    assert text(document, "#chat-lua-result-2 .chat-lua-duration") == "8 ms"
    assert text(document, "#chat-lua-result-3 .chat-lua-error") == "denied"
  end

  defp editor(assigns) do
    ~H"""
    <.form for={@form} id="agent-editor">
      <.input field={@form[:name]} label="Name" />
      <.input field={@form[:enabled]} type="checkbox" label="Enabled" />
      <.input field={@form[:tags]} type="select" multiple options={[{"Review", "review"}]} />
      <.input field={@form[:revision]} type="hidden" />
      <.input field={@form[:notes]} type="textarea" />
    </.form>
    """
  end

  defp agent_list(assigns) do
    ~H"""
    <section>
      <.header>
        Agents
        <:subtitle>Saved definitions</:subtitle>
        <:actions><.button navigate="/agents/new">New</.button></:actions>
      </.header>
      <.table
        id="agents-table"
        rows={@agents}
        row_id={&"agent-#{&1.id}"}
        row_click={fn _agent -> "show" end}
      >
        <:col :let={agent} label="Name">{agent.name}</:col>
        <:action><.button>Save</.button></:action>
      </.table>
      <.list>
        <:item title="Count">1 saved Agent</:item>
      </.list>
    </section>
    """
  end

  defp test_result(run) do
    render_component(&OperatorWork.test_result/1, run: run, id: "result")
    |> LazyHTML.from_fragment()
  end

  defp draft_card(draft, revision, rerun_recorded) do
    render_component(&OperatorWork.draft_card/1,
      draft: draft,
      revision: revision,
      rerun_recorded: rerun_recorded,
      jidoka_prefix: "/tools"
    )
    |> LazyHTML.from_fragment()
  end

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp exists?(document, selector), do: Enum.count(LazyHTML.query(document, selector)) > 0
end

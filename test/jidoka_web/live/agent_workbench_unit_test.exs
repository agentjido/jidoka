defmodule JidokaWeb.AgentWorkbenchUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaLink, as: Link
  alias JidokaWeb.AgentWorkbenchLive, as: Workbench
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @moduletag :unit
  @owner %{id: "owner"}
  @scope %{user: @owner}
  @agent "scout"
  @context %{principal: {:human, "owner"}}

  test "renders a failed run and allows retry only on a newer saved revision" do
    failed = {:ok, %{run("failed", :failed, 1) | reason: "Model unavailable", stage: :inference}}
    current = open(1, %{"run" => "failed"}, failed)
    document = render(current)
    assert text(document, "#agent-test-result[data-status=failed]") =~ "Model unavailable"

    assert exists?(
             document,
             "#edit-failed-agent[href='/tools/agents/scout?run=failed&view=definition']"
           )

    refute exists?(document, "#rerun-agent-test")

    revised = open(2, %{"run" => "failed"}, failed)
    assert text(render(revised), "#rerun-agent-test button") == "Run same input on revision 2"

    expect(Link, :agents, fn {:start_test, @owner, @agent,
                              %{id: "retry", rerun_of: "failed", revision: 2}} ->
      {:ok, run("retry", :running, 2)}
    end)

    assert {:noreply, result} =
             Workbench.handle_event(
               "rerun-agent-test",
               %{"test" => %{"id" => "retry", "version" => "2"}},
               revised
             )

    assert {:live, :patch, %{to: "/tools/agents/scout?run=retry"}} = result.redirected
  end

  test "keeps an invalid test input, reports unavailable runs, and links a successful rerun" do
    missing = open(2, %{"run" => "missing"}, {:error, :test_run_not_found})
    document = render(missing)
    assert text(document, "#flash-error") =~ "This test run is unavailable."
    refute exists?(document, "#agent-test-result")

    expect(Link, :agents, fn {:start_test, @owner, @agent, %{id: "new", input: "  ", revision: 2}} ->
      {:error, :invalid_test_input}
    end)

    assert {:noreply, invalid} =
             Workbench.handle_event(
               "run-agent-test",
               %{"test" => %{"id" => "new", "input" => "  ", "version" => "2"}},
               missing
             )

    assert text(render(invalid), "#flash-error") =~ "16,000 bytes"
    assert invalid.assigns.test_form[:input].value == "  "

    successful =
      open(
        2,
        %{"run" => "success"},
        {:ok, %{run("success", :succeeded, 2) | output: "Found the owner.", rerun_of: "original"}}
      )

    document = render(successful)
    assert text(document, "#agent-test-reply") == "Found the owner."
    assert exists?(document, "#original-agent-test[href='/tools/agents/scout?run=original']")
    refute exists?(document, "#rerun-agent-test")
  end

  test "polls only the active test and offers an unknown outcome again on the same revision" do
    active = open(2, %{"run" => "active"}, {:ok, run("active", :running, 2)})
    assert exists?(render(active), "#agent-test-result[data-status=running]")
    refute exists?(render(active), "#run-agent-test")
    assert {:noreply, ^active} = Workbench.handle_info({:poll_agent_test, @agent, "old"}, active)

    expect(Link, :agents, fn {:get_test, @owner, @agent, "active"} ->
      {:ok, run("active", :unknown, 2)}
    end)

    assert {:noreply, refreshed} =
             Workbench.handle_info({:poll_agent_test, @agent, "active"}, active)

    assert exists?(render(refreshed), "#agent-test-result[data-status=unknown]")
    assert exists?(render(refreshed), "#rerun-agent-test input[value='2']")
  end

  test "rejects invalid JSON without leaving the editor and keeps the submitted document" do
    editor = open(2, %{"view" => "definition"})

    assert {:noreply, failed} =
             Workbench.handle_event(
               "save-document",
               %{"definition" => %{"base_version" => "2", "document" => "{oops"}},
               editor
             )

    document = render(failed)
    assert exists?(document, "#advanced-agent-definition[open]")
    assert text(document, "#definition_document") == "{oops"
    assert text(document, "#flash-error") =~ "The definition could not be saved."
  end

  test "account selection shows the approved model and preserves a revoked selection" do
    id = "owner:12345678"
    fields = %{"name" => "Scout", "model" => "openai:direct", "prompt" => "Review"}
    account = %{name: "Research", id: id, model: "openai:approved"}
    stub(Link, :inference, fn {:connections, @owner} -> {:ok, [account]} end)
    socket = open(2, %{}, nil, fields)
    assert exists?(render(socket), "#agent-account option[value='#{id}']")
    params = %{"agent" => Map.put(fields, "inference_connection_id", id)}
    assert {:noreply, selected} = Workbench.handle_event("select-connection", params, socket)
    assert exists?(render(selected), "#agent_model[value='openai:approved'][readonly]")

    for reason <- [:inference_connection_denied, :inference_connection_unavailable] do
      expect(Link, :agents, fn {:revise_fields, @owner, @agent, 2, _} -> {:error, reason} end)
      assert {:noreply, failed} = Workbench.handle_event("save-agent-revision", params, selected)
      assert text(render(failed), "#flash-error") =~ "account"
    end

    stub(Link, :inference, fn {:connections, @owner} -> {:error, :offline} end)
    unavailable = open(2, %{}, nil, params["agent"])
    assert text(render(unavailable), "#agent-account option[selected]") == "Unavailable account"
  end

  test "shows the current revision on an edit conflict and keeps submitted fields" do
    editor = open(2, %{"view" => "definition"})
    fields = %{"name" => "Scout Reviewer", "prompt" => "Review notes"}

    expect(Link, :agents, fn {:revise_fields, @owner, @agent, 2, ^fields} ->
      {:error, {:agent_stream_conflict, 3}}
    end)

    assert {:noreply, conflict} =
             Workbench.handle_event("save-agent-revision", %{"agent" => fields}, editor)

    document = render(conflict)
    assert text(document, "#agent-revision-conflict") =~ "The current revision is 3."
    assert exists?(document, "#agent_name[value='Scout Reviewer']")
    assert exists?(document, "#reload-agent-revision[href='/tools/agents/scout']")

    expect(Link, :agents, fn {:revise_fields, @owner, @agent, 2, ^fields} ->
      {:error, %{issues: [%{path: ["name"], message: "Name exceeds the field limit."}]}}
    end)

    assert {:noreply, invalid} =
             Workbench.handle_event("save-agent-revision", %{"agent" => fields}, editor)

    assert text(render(invalid), "#agent-revision-form .jidoka-field__errors") ==
             "Name exceeds the field limit."

    expect(Link, :agents, fn {:revise_fields, @owner, @agent, 2, ^fields} ->
      {:ok, %{stream_version: 2, definition_version: 2}}
    end)

    assert {:noreply, unchanged} =
             Workbench.handle_event("save-agent-revision", %{"agent" => fields}, editor)

    assert {:live, :patch, %{to: "/tools/agents/scout"}} = unchanged.redirected
    assert Phoenix.Flash.get(unchanged.assigns.flash, :info) == "No changes to save."
  end

  test "passes the selected definition version on JSON save and on history restore" do
    editor = open(2, %{"view" => "history"})
    original = %{"name" => "Scout Reviewer"}
    params = %{"definition" => %{"document" => Jason.encode!(original), "base_version" => "2"}}

    expect(Link, :agents, fn @context, {:revise, @agent, ^original, 2} ->
      {:ok, %{stream_version: 3}}
    end)

    assert {:noreply, saved} = Workbench.handle_event("save-document", params, editor)
    assert {:live, :patch, %{to: "/tools/agents/scout"}} = saved.redirected

    expect(Link, :agents, fn @context, {:revise, @agent, ^original, 2} ->
      {:error, %{"code" => "agent_stream_conflict", "current_stream_version" => 3}}
    end)

    assert {:noreply, conflict} = Workbench.handle_event("save-document", params, editor)
    assert text(render(conflict), "#flash-error") =~ "This definition changed."

    expect(Link, :agents, fn {:restore, @agent, 1, 2} -> {:ok, %{definition_version: 3}} end)

    assert {:noreply, restored} =
             Workbench.handle_event("restore", %{"version" => "1", "base-version" => "2"}, editor)

    assert {:live, :patch, %{to: "/tools/agents/scout"}} = restored.redirected

    assert Phoenix.Flash.get(restored.assigns.flash, :info) ==
             "Definition restored as revision 3."
  end

  test "opens Chat from a selected definition and reports a failed room lookup" do
    editor = open(2, %{})
    assert exists?(render(editor), "#open-agent-chat")

    for {result, expected} <- [
          {{:ok, %{"room_id" => "private"}},
           {:live, :redirect, %{to: "/tools/chat/private", kind: :push}}},
          {{:error, :unavailable}, nil}
        ] do
      expect(Link, :authentication, fn {:chat_context, @scope, "chat.rooms.open_dm", @agent} ->
        {:ok, @context}
      end)

      expect(Link, :chat, fn @context, {:open_dm, @agent} -> result end)

      assert {:noreply, next} = Workbench.handle_event("open-chat", %{}, editor)
      assert next.redirected == expected

      if expected == nil do
        assert text(render(next), "#flash-error") =~ "The Chat room could not be opened."
      end
    end
  end

  test "creates a blank definition or imports a JSON document from the unselected Workbench" do
    assert {:noreply, index} = Workbench.handle_params(%{}, "/", open(2, %{}))
    assert exists?(render(index), "#create-blank-definition")

    expect(Link, :authentication, fn {:agent_context, @scope, "operator"} -> {:ok, @context} end)

    expect(Link, :agents, fn @context, {:create_blank, "operator", "operator"} ->
      {:error, :reserved_agent}
    end)

    params = %{"definition" => %{"id" => "operator"}}
    assert {:noreply, reserved} = Workbench.handle_event("create-blank", params, index)
    assert text(render(reserved), "#flash-error") =~ "reserved for the built-in Operator"

    expect(Link, :authentication, fn {:agent_context, @scope, "reader"} -> {:ok, @context} end)

    expect(Link, :agents, fn @context, {:create_blank, "reader", "reader"} ->
      {:ok, %{"id" => "reader"}}
    end)

    params = %{"definition" => %{"id" => "reader"}}
    assert {:noreply, created} = Workbench.handle_event("create-blank", params, index)
    assert {:live, :patch, %{to: "/tools/agents/reader"}} = created.redirected

    document = %{"id" => "reviewer", "name" => "Reviewer"}
    expect(Link, :agents, fn {:create_document, ^document} -> {:ok, %{id: "reviewer"}} end)
    params = %{"definition" => %{"document" => Jason.encode!(document)}}
    assert {:noreply, imported} = Workbench.handle_event("save-document", params, index)
    assert {:live, :patch, %{to: "/tools/agents/reviewer"}} = imported.redirected
  end

  test "leaves a usable Workbench when definitions or editor data cannot be loaded" do
    editor = open(2, %{})
    expect(Link, :agents, fn :list -> {:error, :unavailable} end)
    assert {:noreply, unavailable} = Workbench.handle_params(%{"agent" => @agent}, "/", editor)
    document = render(unavailable)
    assert text(document, "#flash-error") =~ "The Agent definitions could not be loaded."
    refute exists?(document, "#open-agent-chat")
    assert exists?(document, "#create-blank-definition")

    expect(Link, :agents, fn @context, {:get, @agent} ->
      {:ok, %{"id" => @agent, "document" => %{"name" => "Scout"}, "stream_version" => 2}}
    end)

    expect(Link, :agents, 4, fn
      :list -> {:ok, []}
      {:history, @agent} -> {:ok, []}
      {:test_profile, @owner, @agent} -> {:error, :unsupported_test_agent}
      {:editor, @owner, @agent} -> {:error, :unavailable}
    end)

    assert {:noreply, limited} =
             Workbench.handle_params(%{"agent" => @agent, "view" => "tests"}, "/", editor)

    document = render(limited)
    assert exists?(document, "#agent-test-heading")
    refute exists?(document, "#run-agent-test")
    assert text(document, "#agent-test-heading ~ p") == "This Agent has no test profile."
  end

  test "keeps the selected failed run when its Agent revision changes" do
    editor =
      open(2, %{"view" => "definition", "run" => "failed"}, {:ok, run("failed", :failed, 1)})

    fields = %{"name" => "Reviewer", "prompt" => "Review notes"}

    expect(Link, :agents, fn {:revise_fields, @owner, @agent, 2, ^fields} ->
      {:error, %{issues: [%{path: ["tools", 0], message: "This tool is unavailable."}]}}
    end)

    assert {:noreply, invalid} =
             Workbench.handle_event("save-agent-revision", %{"agent" => fields}, editor)

    assert text(render(invalid), "#flash-error [data-part=content]") ==
             "This tool is unavailable."

    assert exists?(render(invalid), "#agent_name[value=Reviewer]")

    expect(Link, :agents, fn {:revise_fields, @owner, @agent, 2, ^fields} ->
      {:ok, %{stream_version: 3, definition_version: 3}}
    end)

    assert {:noreply, saved} =
             Workbench.handle_event("save-agent-revision", %{"agent" => fields}, editor)

    assert {:live, :patch, %{to: "/tools/agents/scout?run=failed"}} = saved.redirected
    assert Phoenix.Flash.get(saved.assigns.flash, :info) == "Saved revision 3."

    params = %{"version" => "1", "base-version" => "older"}
    assert {:noreply, invalid} = Workbench.handle_event("restore", params, editor)
    assert text(render(invalid), "#flash-error") =~ "The definition could not be saved."

    expect(Link, :agents, fn {:restore, @agent, 1, 2} ->
      {:error, {:agent_stream_conflict, 3}}
    end)

    params = %{"version" => "1", "base-version" => "2"}
    assert {:noreply, conflict} = Workbench.handle_event("restore", params, editor)
    assert text(render(conflict), "#flash-error") =~ "This definition changed."
  end

  test "maps rejected test requests to recovery instructions" do
    editor = open(2, %{"run" => "failed"}, {:ok, run("failed", :failed, 1)})

    for {reason, text} <- [
          {:test_revision_required, "Save a newer revision"},
          {:test_run_not_retryable, "Only a failed or unknown outcome"},
          {:test_request_conflict, "This request changed"},
          {:unsupported_test_agent, "Use a basic chat Agent"},
          {{:agent_stream_conflict, 3}, "This definition changed"},
          {%{issues: [%{message: "The selected input is unavailable."}]},
           "The selected input is unavailable."}
        ] do
      expect(Link, :agents, fn
        {:start_test, @owner, @agent, %{id: "retry", revision: 2, rerun_of: "failed"}} ->
          {:error, reason}
      end)

      params = %{"test" => %{"id" => "retry", "version" => "2"}}
      assert {:noreply, failed} = Workbench.handle_event("rerun-agent-test", params, editor)
      assert text(render(failed), "#flash-error") =~ text
      assert exists?(render(failed), "#rerun-agent-test")
    end

    for fields <- [%{"id" => "retry", "version" => "2.1"}, %{"id" => "retry"}] do
      assert {:noreply, invalid} =
               Workbench.handle_event("run-agent-test", %{"test" => fields}, editor)

      assert text(render(invalid), "#flash-error [data-part=content]") ==
               "The Agent test is unavailable."
    end
  end

  defp open(
         revision,
         params,
         run_result \\ nil,
         fields \\ %{"name" => "Scout", "prompt" => "Read notes"}
       ) do
    run_id = params["run"]
    agent = %{id: @agent, document: %{"name" => "Scout"}}

    stub(Link, :authentication, fn
      {:agent_context, @scope, @agent} -> {:ok, @context}
      :sign_out_path -> "/sign-out"
    end)

    stub(Link, :agents, fn
      {:get_test, @owner, @agent, ^run_id} ->
        run_result

      :operator_id ->
        "operator"

      :list ->
        {:ok, [agent]}

      {:history, @agent} ->
        {:ok, [%{definition_version: revision}]}

      {:test_profile, @owner, @agent} ->
        {:ok, %{revision: revision}}

      {:editor, @owner, @agent} ->
        {:ok,
         %{
           fields: fields,
           stream_version: revision,
           definition_version: revision,
           live_revision: 1
         }}
    end)

    expect(Link, :agents, fn @context, {:get, @agent} ->
      {:ok,
       %{
         "id" => @agent,
         "document" => agent.document,
         "stream_version" => revision,
         "definition_version" => revision
       }}
    end)

    socket = %Socket{
      assigns: %{__changed__: %{}, flash: %{}},
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }

    socket = assign(socket, current_scope: @scope, jidoka_prefix: "/tools")
    {:ok, socket} = Workbench.mount(%{}, %{}, socket)
    {:noreply, socket} = Workbench.handle_params(Map.put(params, "agent", @agent), "/", socket)
    socket
  end

  defp run(id, status, revision) do
    %{
      id: id,
      status: status,
      revision: revision,
      model: "model",
      input: "Review notes",
      output: nil,
      reason: nil,
      stage: nil,
      rerun_of: nil
    }
  end

  defp render(socket),
    do: render_component(&Workbench.render/1, socket.assigns) |> LazyHTML.from_fragment()

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp exists?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))
end

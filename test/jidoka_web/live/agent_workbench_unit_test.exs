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

  setup_all do
    :ok = Mimic.copy(Link)
  end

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

  defp open(revision, params, run_result \\ nil) do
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
           fields: %{"name" => "Scout", "prompt" => "Read notes"},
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

  defp exists?(document, selector), do: Enum.count(LazyHTML.query(document, selector)) > 0
end

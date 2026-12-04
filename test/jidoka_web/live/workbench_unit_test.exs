defmodule JidokaWeb.WorkbenchUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaLink, as: Link
  alias JidokaWeb.{ActionWorkbenchLive, SystemWorkbenchLive}
  alias Phoenix.LiveView.Socket

  @moduletag :unit

  setup_all do
    :ok = Mimic.copy(Link)
  end

  describe "Action workbench" do
    test "selects the requested version, fills samples, and lists Agents that use it" do
      properties = %{
        "count" => %{"type" => "integer"},
        "ratio" => %{"type" => "number"},
        "enabled" => %{"type" => "boolean"},
        "tags" => %{"type" => "array"},
        "details" => %{"type" => "object"},
        "note" => %{"type" => "string"},
        "mode" => %{"type" => "string", "default" => "check"}
      }

      reads = %{
        "count" => ["integer"],
        "ratio" => ["number"],
        "enabled" => ["boolean"],
        "tags" => ["array"],
        "details" => ["object"],
        "label" => ["string"],
        "note" => ["string"]
      }

      action =
        action("actions/verify/v1", 2)
        |> Map.put("input_schema", %{"properties" => properties})
        |> Map.put("state_requirements", %{
          "reads" => reads,
          "writes" => %{"count" => ["integer"]},
          "write_refinements" => %{"count" => ["positive"]}
        })

      expect(Link, :agents, fn :actions ->
        [
          action("checks/report", 1),
          action,
          Map.put(action("actions/internal/v1", 1), "workbench_testable", false)
        ]
      end)

      expect(Link, :agents, fn :list ->
        {:ok, [agent("reviewer", "verify", action["key"]), agent("reader", "read", "unrelated")]}
      end)

      {:ok, socket} = ActionWorkbenchLive.mount(%{}, %{}, socket())

      {:noreply, socket} =
        ActionWorkbenchLive.handle_params(%{"action" => "verify-v2"}, "/", socket)

      document = render(ActionWorkbenchLive, socket)

      assert text(document, "#action-usage-reviewer") =~ "verify"
      assert [] = elements(document, "#action-usage-reader, #action-internal")
      assert [_] = elements(document, "#action-verify-v2[href='/tools/actions/verify-v2']")

      assert [_] =
               elements(document, "#action-#{Base.url_encode64("checks/report", padding: false)}")

      assert text(document, "#action-state-writes li") =~ "integer"
      assert text(document, "#action-write-refinements li") =~ "positive"

      assert Jason.decode!(text(document, "#runner_input")) == %{
               "count" => 1,
               "ratio" => 1,
               "enabled" => true,
               "tags" => [],
               "details" => %{},
               "note" => "",
               "mode" => "check"
             }

      assert Jason.decode!(text(document, "#runner_state")) == %{
               "count" => 0,
               "ratio" => 0,
               "enabled" => false,
               "tags" => [],
               "details" => %{},
               "label" => "Workbench Agent",
               "note" => ""
             }
    end

    test "shows the Action output, keeps invalid input, and clears a previous result" do
      selected = action("actions/verify/v1", 1)
      expect(Link, :agents, fn :actions -> [selected] end)
      expect(Link, :agents, fn :list -> {:error, :unavailable} end)

      {:ok, socket} = ActionWorkbenchLive.mount(%{}, %{}, socket())
      {:noreply, ready} = ActionWorkbenchLive.handle_params(%{"action" => "missing"}, "/", socket)

      document = render(ActionWorkbenchLive, ready)
      assert [_] = elements(document, "#action-usage-empty")
      assert text(document, "#action-contract") =~ "This Action has no input fields."

      expect(Link, :agents, fn
        {:test_action, %{"id" => "actions/verify/v1", "vsn" => 1}, %{"count" => 2},
         %{"total" => 8}} ->
          {:ok, %{"output" => %{"total" => 10}}}
      end)

      {:noreply, completed} = submit(ready, ~s({"count":2}), ~s({"total":8}))

      assert %{"total" => 10} =
               Jason.decode!(text(render(ActionWorkbenchLive, completed), "#action-output"))

      {:noreply, failed} = submit(completed, "[]", "{}")
      document = render(ActionWorkbenchLive, failed)
      assert text(document, "#runner_input") == "[]"
      assert text(document, "#flash-error") =~ "Action input must be one JSON object."
      assert [] = elements(document, "#action-run-result")

      {:noreply, failed} = submit(ready, "{}", "{")

      assert text(render(ActionWorkbenchLive, failed), "#flash-error") =~
               "State before is not valid JSON"
    end

    test "shows errors from the Action and cannot submit without a selection" do
      expect(Link, :agents, fn :actions -> [] end)
      expect(Link, :agents, fn :list -> {:ok, []} end)
      {:ok, socket} = ActionWorkbenchLive.mount(%{}, %{}, socket())
      {:noreply, empty} = ActionWorkbenchLive.handle_params(%{}, "/", socket)
      {:noreply, rejected} = submit(empty, "{}", "{}")

      document = render(ActionWorkbenchLive, rejected)
      assert [] = elements(document, "#action-runner-form")
      assert text(document, "#flash-error") =~ "Select an Action"

      expect(Link, :agents, fn :actions -> [action("actions/verify/v1", 1)] end)
      expect(Link, :agents, fn :list -> {:ok, []} end)
      {:ok, socket} = ActionWorkbenchLive.mount(%{}, %{}, socket())
      {:noreply, ready} = ActionWorkbenchLive.handle_params(%{}, "/", socket)

      for {reason, message} <- [
            {:unavailable, "Action test failed: :unavailable"},
            {ArgumentError.exception("Invalid option"), "Invalid option"}
          ] do
        expect(Link, :agents, fn {:test_action, %{"vsn" => 1}, %{}, %{}} -> {:error, reason} end)
        {:noreply, failed} = submit(ready, "{}", "{}")
        assert text(render(ActionWorkbenchLive, failed), "#flash-error") =~ message
      end
    end
  end

  test "refreshes system health and hides detail when storage is degraded or unavailable" do
    expect(Link, :system_health, fn ->
      %{status: :healthy, target: :desktop, agent_count: 3, revision_count: 5}
    end)

    {:ok, socket} = SystemWorkbenchLive.mount(%{}, %{}, socket())
    document = render(SystemWorkbenchLive, socket)
    assert text(document, "#definition-storage-status") == "healthy"

    assert Enum.map(LazyHTML.query(document, "dt + dd"), &LazyHTML.text/1) == [
             "desktop",
             "3",
             "5"
           ]

    for {status, label, color} <- [
          {"pending", "pending", "text-warning"},
          {:storage_error, "storage error", "text-error"},
          {nil, "nil", "text-error"},
          {10, "unknown", "text-error"}
        ] do
      expect(Link, :system_health, fn -> %{status: status} end)
      {:noreply, refreshed} = SystemWorkbenchLive.handle_event("refresh-health", %{}, socket)
      document = render(SystemWorkbenchLive, refreshed)
      assert text(document, "#definition-storage-status.#{color}") == label
      assert text(document, "#flash-info") =~ "System health refreshed."
      assert [] = elements(document, "dt + dd")
    end
  end

  defp socket do
    assign(
      %Socket{
        assigns: %{__changed__: %{}, flash: %{}},
        private: %{lifecycle: %Phoenix.LiveView.Lifecycle{}, live_temp: %{}}
      },
      current_scope: nil,
      jidoka_prefix: "/tools"
    )
  end

  defp render(view, socket),
    do:
      view
      |> Function.capture(:render, 1)
      |> render_component(socket.assigns)
      |> LazyHTML.from_fragment()

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp elements(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.attributes()

  defp submit(socket, input, state),
    do:
      ActionWorkbenchLive.handle_event(
        "run-action",
        %{"runner" => %{"input" => input, "state" => state}},
        socket
      )

  defp action(id, vsn),
    do: %{
      "id" => id,
      "vsn" => vsn,
      "key" => id <> "@" <> to_string(vsn),
      "name" => "Check",
      "workbench_testable" => true
    }

  defp agent(id, path, target) do
    routes = [%{"path" => path, "handler" => %{"target" => target}}]
    %{id: id, document: %{"name" => id, "definition" => %{"definition" => %{"routes" => routes}}}}
  end
end

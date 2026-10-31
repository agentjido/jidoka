defmodule JidokaWeb.Admin.DashboardLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Jido.Signal
  alias JidokaTest.AgentDocuments

  setup do
    :ok = Jidoka.Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Jidoka.Runtime.reconcile([])
    end)

    :ok
  end

  test "shows Jidoka health and Agent controls", %{conn: conn} do
    agent_id = "admin-#{System.unique_integer([:positive])}"
    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(agent_id, "Admin Agent"))

    {:ok, view, _html} = live(conn, ~p"/admin")

    assert has_element?(view, "#admin-dashboard")
    assert has_element?(view, "#admin-runtime-health")
    assert has_element?(view, "#admin-storage-health", "healthy")
    assert has_element?(view, "#admin-agent-#{agent_id}", "Admin Agent")
    assert has_element?(view, "#admin-enable-#{agent_id}")
    assert has_element?(view, "nav a[href='#admin-overview'].selected", "Overview")
    assert has_element?(view, "nav a[href='#admin-agents']", "Agents")
    assert has_element?(view, "nav a[href='#admin-ingress']", "Ingress")
    refute has_element?(view, "nav a[href='/dev/dashboard']")
    refute has_element?(view, "nav a[href='/dev/mailbox']")
    assert has_element?(view, "#admin-overview", "Owner only")
    refute render(view) =~ ~s(class="btn)

    view |> element("#admin-enable-#{agent_id}") |> render_click()

    assert has_element?(view, "#admin-disable-#{agent_id}")
    assert has_element?(view, "#flash-info", "command completed: enable")

    view |> element("#admin-disable-#{agent_id}") |> render_click()

    assert has_element?(view, "#admin-enable-#{agent_id}")
    assert has_element?(view, "#flash-info", "command completed: disable")

    view |> element("#refresh-admin-dashboard") |> render_click()
    assert has_element?(view, "#flash-info", "Admin data refreshed")
  end

  test "shows the selected Agent ingress mailbox and complete Signal envelope", %{conn: conn} do
    suffix = System.unique_integer([:positive])
    empty_id = "admin-empty-#{suffix}"
    inbox_id = "admin-inbox-#{suffix}"

    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(empty_id, "A Empty"))
    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(inbox_id, "Z Inbox"))

    signal =
      Signal.new!("agent.greet", %{"message" => "Inspect this Signal"},
        source: "/tests/admin",
        subject: "customer/42"
      )

    assert {:ok, {:created, item}} = Jidoka.put_inbox_signal(inbox_id, signal)

    {:ok, view, _html} = live(conn, ~p"/admin")

    assert has_element?(view, "#admin-inbox-agent-#{empty_id}.primary")
    assert has_element?(view, "#admin-inbox-items-empty")

    view |> element("#admin-view-inbox-#{inbox_id}") |> render_click()

    assert has_element?(view, "#admin-inbox-agent-#{inbox_id}.primary")
    assert has_element?(view, "#admin-inbox-state", "jidoka://agents/#{inbox_id}/ingress")
    assert has_element?(view, "#admin-inbox-item-#{item.id}", "agent.greet")
    assert has_element?(view, "#admin-inbox-item-#{item.id}", "available")
    assert has_element?(view, "#admin-inbox-item-#{item.id}", "/tests/admin")

    view |> element("#admin-inspect-inbox-item-#{item.id}") |> render_click()

    assert has_element?(view, "#admin-inbox-envelope", "Inspect this Signal")
    assert has_element?(view, "#admin-inbox-envelope", "customer/42")
  end

  @tag authenticated: false
  test "requires a completed owner session", %{conn: conn} do
    {:ok, owner} = JidokaWeb.ConnCase.register_incomplete_user()

    conn =
      conn
      |> init_test_session(%{})
      |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin")
  end
end

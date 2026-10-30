defmodule JidokaWeb.Admin.DashboardLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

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
    assert has_element?(view, "nav a[href='/dev/dashboard']", "Runtime")
    assert has_element?(view, "nav a[href='/dev/mailbox']", "Mailbox")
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

  @tag authenticated: false
  test "is available before owner setup", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin")

    assert has_element?(view, "#admin-dashboard")
  end
end

defmodule JidokaWeb.Admin.DashboardLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaTest.ActorDocuments

  setup do
    :ok = Jidoka.Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Jidoka.Runtime.reconcile([])
    end)

    :ok
  end

  test "shows Jidoka health and Actor controls", %{conn: conn} do
    actor_id = "admin-#{System.unique_integer([:positive])}"
    assert {:ok, _actor} = Jidoka.create_actor(ActorDocuments.greeter(actor_id, "Admin Actor"))

    {:ok, view, _html} = live(conn, ~p"/admin")

    assert has_element?(view, "#admin-dashboard")
    assert has_element?(view, "#admin-runtime-health")
    assert has_element?(view, "#admin-storage-health", "healthy")
    assert has_element?(view, "#admin-actor-#{actor_id}", "Admin Actor")
    assert has_element?(view, "#admin-enable-#{actor_id}")
    assert has_element?(view, "nav a[href='#admin-overview'].selected", "Overview")
    assert has_element?(view, "nav a[href='#admin-actors']", "Actors")
    assert has_element?(view, "nav a[href='/dev/dashboard']", "Runtime")
    assert has_element?(view, "nav a[href='/dev/mailbox']", "Mailbox")
    refute render(view) =~ ~s(class="btn)

    view |> element("#admin-enable-#{actor_id}") |> render_click()

    assert has_element?(view, "#admin-disable-#{actor_id}")
    assert has_element?(view, "#flash-info", "command completed: enable")

    view |> element("#admin-disable-#{actor_id}") |> render_click()

    assert has_element?(view, "#admin-enable-#{actor_id}")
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

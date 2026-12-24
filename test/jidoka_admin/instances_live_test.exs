defmodule JidokaAdmin.InstancesLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaAdmin.Traces
  alias JidokaTest.ReviewHost

  @moduletag authenticated: false

  setup do
    ReviewHost.start!()
    :ok
  end

  test "filters and pages a durable fleet without activating it", %{conn: conn} do
    for number <- 10..35, do: create("page-#{number}")

    assert {:ok, view, _} = live(conn, ~p"/admin/runtime")
    assert has_element?(view, "#admin-context-instances-rows tr:nth-child(25)")
    refute has_element?(view, "#admin-context-instances-rows", "instance:page-35")

    filter(view, "idle")
    view |> element("#admin-context-instances a", "Next page") |> render_click()

    assert has_element?(view, "#admin-context-instances-rows", "instance:page-35")
    refute has_element?(view, "#admin-context-instances-rows tr:nth-child(2)")
    view |> element("#admin-context-instances-rows a", "instance:page-35") |> render_click()
    assert has_element?(view, "#admin-context-instance-rows", "instance:page-35")
    assert has_element?(view, "#admin-context-instances a", "First page")
    refute has_element?(view, "#admin-context-instances-rows", "instance:page-10")

    filter(view, "completed")
    assert has_element?(view, "#admin-context-instances-empty", "No instances match")
    refute has_element?(view, "#admin-context-instance")
    view |> element("#admin-clear-instance-filters") |> render_click()
    assert has_element?(view, "#admin-context-instances-rows", "instance:page-10")
  end

  test "shows the wait and wake time, then links finished work to its Session and trace", %{
    conn: conn
  } do
    a = create("queue:12:34")
    b = create("service")
    assert {:ok, op} = Jidoka.start_operation(a.agent_id, ReviewHost.request("review-1"))

    assert {:ok, _} =
             Jidoka.start_operation(b.agent_id, ReviewHost.request("service-1", "service.start"))

    for _ <- 1..2 do
      assert {:ok, [decision]} = Jidoka.list_decisions(:reviewer)
      assert :ok = Jidoka.answer_decision(:reviewer, decision, "approve")
    end

    Jidoka.StorageCase.restart_jido!()
    assert {:ok, view, _} = live(conn, ~p"/admin/runtime")

    assert has_element?(
             view,
             "#admin-context-instances-rows tr",
             ~r/instance:queue:12:34.*Completed.*Passivated/s
           )

    refute has_element?(view, "main", "private")
    filter(view, "waiting")

    assert has_element?(
             view,
             "#admin-context-instances-rows tr",
             ~r/instance:service.*Waiting.*Passivated.*service.*UTC/s
           )

    refute has_element?(view, "#admin-context-instances-rows", a.agent_id)
    view |> element("#admin-context-instances-rows a", b.agent_id) |> render_click()
    assert has_element?(view, "#admin-context-instance-rows", "service-1")

    filter(view, "completed")
    view |> element("#admin-context-instances-rows a", a.agent_id) |> render_click()

    assert has_element?(
             view,
             "#admin-context-instance-rows a[href='/admin/traces?session=#{op.id}']"
           )

    assert has_element?(
             view,
             "#admin-context-instance-rows a[href='/admin/sessions?agent=instance%3Aqueue%3A12%3A34']"
           )

    refute has_element?(view, "main", "private")

    assert {:ok, sessions, _} = live(conn, Traces.path(:sessions, agent: a.agent_id))
    assert has_element?(sessions, "#admin-session-instance a", a.agent_id)
    assert has_element?(sessions, "#admin-headless-sessions a", "review-1")
    assert {:ok, trace, _} = live(conn, Traces.path(:traces, session: op.id))
    path = Traces.agent_path(a.agent_id)
    assert has_element?(trace, "#admin-session-facts a[href='#{path}']", a.agent_id)
    assert [%{kind: "Instance", path: ^path}] = Traces.lookup(a.agent_id)

    for instance <- [a, b] do
      assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, instance.address)
    end
  end

  defp filter(view, state) do
    fields = %{definition: "review", revision: "1", state: state}
    view |> form("#admin-instance-filters", fleet: fields) |> render_submit()
    assert_patch(view, Traces.path(:runtime, definition: "review", revision: "1", state: state))
  end

  defp create(key) do
    assert {:ok, instance} = Jidoka.create_agent_instance("review", key, definition_version: 1)
    instance
  end
end

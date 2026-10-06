defmodule JidokaWeb.ActionWorkbenchLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaTest.ActorDocuments

  test "shows Actions as a peer library with shareable routes", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actions/greet")

    assert has_element?(view, "#action-workbench")
    assert has_element?(view, "#action-library")
    assert has_element?(view, "#action-greet", "actions/greet/v1")
    assert has_element?(view, "#action-contract")
    assert has_element?(view, "#action-input-message", "string")
    assert has_element?(view, "#action-state-reads", "greetings")
    assert has_element?(view, "#action-state-writes", "last_response")
    assert has_element?(view, "#action-write-refinements", "exclusiveMinimum")
    assert has_element?(view, "#raw-action-contract")

    view |> element("#action-increment") |> render_click()
    assert_patch(view, ~p"/actions/increment")
    assert has_element?(view, "#action-inspector", "actions/increment/v1")
  end

  test "shows Actors that use the selected Action", %{conn: conn} do
    id = "action-usage-#{System.unique_integer([:positive])}"
    assert {:ok, _actor} = Jidoka.create_actor(ActorDocuments.greeter(id, "Usage Actor"))

    {:ok, view, _html} = live(conn, ~p"/actions/greet")

    assert has_element?(view, "#action-usage-#{id}", "Usage Actor")
    assert has_element?(view, "#action-usage-#{id}", "actor.greet")
  end

  test "runs an Action in memory and shows state before and after", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actions/increment")

    view
    |> form("#action-runner-form",
      runner: %{
        input: Jason.encode!(%{"amount" => 3}),
        state: Jason.encode!(%{"count" => 4})
      }
    )
    |> render_submit()

    assert has_element?(view, "#action-run-result")
    assert has_element?(view, "#action-state-before", "4")
    assert has_element?(view, "#action-state-after", "7")
    assert has_element?(view, "#action-state-after", "last_change")
  end

  test "keeps invalid Action test input in the runner", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/actions/increment")

    view
    |> form("#action-runner-form",
      runner: %{
        input: Jason.encode!(%{"amount" => "three"}),
        state: Jason.encode!(%{"count" => 4})
      }
    )
    |> render_submit()

    refute has_element?(view, "#action-run-result")
    assert has_element?(view, "#flash-error", "Action test failed")
    assert has_element?(view, "#runner_input", "three")
  end
end

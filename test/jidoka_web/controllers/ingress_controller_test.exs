defmodule JidokaWeb.IngressControllerTest do
  use JidokaWeb.ConnCase, async: false

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Ingress
  alias JidokaTest.AgentDocuments

  @tag authenticated: false
  test "POST /api/agents/:id/ingress/signals accepts and deduplicates a Signal", %{
    conn: conn
  } do
    assert :ok = Jidoka.Settings.put("onboarding.completed", true)
    id = unique_id("http")
    assert {:ok, _agent} = Agents.create(AgentDocuments.greeter(id, "HTTP"))
    assert {:ok, %{token: token}} = Ingress.rotate_token(id)

    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/tests/http")
    path = "/api/agents/#{id}/ingress/signals"

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> post(path, Signal.Codec.to_map(signal))

    assert %{
             "result" => "created",
             "inbox_item" => %{
               "agent_id" => ^id,
               "signal_id" => signal_id,
               "state" => "available"
             }
           } = json_response(conn, 202)

    assert signal_id == signal.id

    duplicate_conn =
      build_conn()
      |> put_req_header("authorization", "Bearer #{token}")
      |> post(path, Signal.Codec.to_map(signal))

    assert %{"result" => "duplicate"} = json_response(duplicate_conn, 200)
    assert {:ok, [_item]} = Ingress.list(id)
  end

  @tag authenticated: false
  test "Ingress requires its Agent token", %{conn: conn} do
    assert :ok = Jidoka.Settings.put("onboarding.completed", true)
    id = unique_id("unauthorized")
    assert {:ok, _agent} = Agents.create(AgentDocuments.greeter(id, "Unauthorized"))

    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/tests/http")
    conn = post(conn, "/api/agents/#{id}/ingress/signals", Signal.Codec.to_map(signal))

    assert %{"error" => %{"code" => "missing_inbox_token"}} = json_response(conn, 401)
    assert {:ok, []} = Ingress.list(id)
  end

  @tag authenticated: false
  test "Ingress is closed until global setup is complete", %{conn: conn} do
    id = unique_id("setup-required")
    assert {:ok, _agent} = Agents.create(AgentDocuments.greeter(id, "Setup required"))
    assert {:ok, %{token: token}} = Ingress.rotate_token(id)

    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/tests/http")

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> post("/api/agents/#{id}/ingress/signals", Signal.Codec.to_map(signal))

    assert %{"error" => %{"code" => "setup_required"}} = json_response(conn, 503)
    assert {:ok, []} = Ingress.list(id)
  end

  defp unique_id(label), do: "#{label}-#{System.unique_integer([:positive])}"
end

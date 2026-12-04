Code.require_file("link_helper.exs", __DIR__)

defmodule JidokaLinkTest.MiddlewareTest do
  use ExUnit.Case, async: false

  import JidokaLinkTest.Helpers

  @moduletag :unit

  import ExUnit.CaptureLog

  alias Jido.Signal
  alias Jido.Signal.Codec

  setup do
    defaults = Application.fetch_env!(:jidoka, :link_middleware)
    level = Logger.level()
    Logger.configure(level: :debug)

    on_exit(fn ->
      Logger.configure(level: level)
    end)

    %{defaults: defaults, context: %{principal: {:agent, "private-actor"}, grants: MapSet.new()}}
  end

  test "logs a local request and reply without logging their data" do
    logs =
      capture_log(fn ->
        assert nil == JidokaLink.authentication({:scope, %{"token" => "private-token"}})
        assert "/sign-in" = JidokaLink.authentication(:sign_in_path)
      end)

    assert logs =~ "JidokaLink inbound operation=authentication.scope"
    assert logs =~ "JidokaLink inbound operation=authentication.sign_in_path"
    assert logs =~ ~s(JidokaLink outbound type="jidoka.link.reply" reply_to=)
    refute logs =~ "private-token"
    refute logs =~ "/sign-in"
  end

  test "logs a published request and its error reply with the same correlation ID", %{
    context: context
  } do
    request = agent_query("published-request")

    logs =
      capture_log(fn ->
        assert {:ok, %Signal{data: %{"error" => %{"code" => "forbidden"}}}} =
                 JidokaLink.handle(context, request)
      end)

    assert logs =~ ~s(JidokaLink inbound operation=agents.get id="published-request")
    assert logs =~ ~s(JidokaLink outbound type="jidoka.link.reply" reply_to="published-request")
    refute logs =~ "private-target"
    refute logs =~ "private-actor"

    logs =
      capture_log(fn ->
        assert {:error, :invalid_context} = JidokaLink.handle(nil, request)
      end)

    assert logs =~ "JidokaLink inbound"
    refute logs =~ "JidokaLink outbound"
  end

  test "one configuration list controls both directions", %{defaults: defaults} do
    put_test_env(:jidoka, :link_middleware, [__MODULE__ | defaults])

    logs =
      capture_log(fn ->
        assert "/sign-in" = JidokaLink.authentication(:sign_in_path)
      end)

    assert_receive {:middleware, :inbound}
    assert_receive {:middleware, :outbound}
    assert logs =~ ~s(id="middleware-test")
    assert logs =~ ~s(reply_to="middleware-test")

    Application.put_env(:jidoka, :link_middleware, [])

    assert capture_log(fn -> assert "/sign-in" = JidokaLink.authentication(:sign_in_path) end) ==
             ""

    refute_received {:middleware, _direction}
  end

  test "each Signal and reply in a batch goes through middleware", %{context: context} do
    ids = ["batch-first", "batch-second"]
    requests = Enum.map(ids, &agent_query/1)

    logs =
      capture_log(fn ->
        assert {:ok, _reply} = JidokaLink.handle_json(context, Codec.serialize!(requests))
      end)

    for id <- ids do
      assert logs =~ ~s(JidokaLink inbound operation=agents.get id="#{id}")
      assert logs =~ ~s(JidokaLink outbound type="jidoka.link.reply" reply_to="#{id}")
    end
  end

  defp agent_query(id) do
    Signal.new!("jidoka.link.query.agents.get", %{"id" => "private-target"},
      id: id,
      source: "/link-test",
      dataschema: "urn:jidoka:link:agents.get:1"
    )
  end

  def call(:inbound, signal) do
    send(self(), {:middleware, :inbound})
    %{signal | id: "middleware-test"}
  end

  def call(:outbound, signal) do
    send(self(), {:middleware, :outbound})
    signal
  end
end

defmodule JidokaLinkTest.Helpers do
  @moduledoc false

  use Boundary,
    top_level?: true,
    deps: [JidokaLink, JidokaTest.Integration.LinkClient],
    check: [aliases: true]

  import ExUnit.Assertions

  alias Jido.Signal
  alias Jido.Signal.Codec
  alias JidokaTest.Integration.LinkClient

  def json_result(context, kind, operation, input, version \\ 1) do
    signal = LinkClient.signal(kind, operation, input, version)
    assert {:ok, json} = JidokaLink.handle_json(context, Codec.serialize!(signal))
    assert {:ok, %Signal{type: "jidoka.link.reply"} = reply} = Codec.deserialize(json)
    assert reply.id != signal.id
    assert reply.extensions["linkreplyto"] == signal.id
    reply.data
  end

  def put_test_env(app, key, value) do
    restore_key = {__MODULE__, app, key}

    unless Process.get(restore_key) do
      previous = Application.fetch_env(app, key)

      ExUnit.Callbacks.on_exit(fn ->
        restore_env(app, key, previous)
      end)

      Process.put(restore_key, true)
    end

    Application.put_env(app, key, value)
  end

  defp restore_env(app, key, previous) do
    case previous do
      {:ok, value} -> Application.put_env(app, key, value)
      :error -> Application.delete_env(app, key)
    end
  end
end

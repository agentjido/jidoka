defmodule JidokaWeb.LinkSocketUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias JidokaLink, as: Link
  alias JidokaWeb.LinkSocket

  @moduletag :unit
  @context %{principal: {:agent, "scout"}}
  @events Map.put(@context, :event_stream, "stream")
  @message {:jidoka_link_event, "stream", %{type: "jidoka.link.event.chat.changed"}}

  setup_all do
    :ok = Mimic.copy(Link)
  end

  test "passes the token to Link and opens a stream only while the credential is active" do
    expect(Link, :authentication, fn {:external_context, "expired", "link"} ->
      {:error, :expired}
    end)

    assert :error = LinkSocket.connect(%{connect_info: %{auth_token: "expired"}})
    assert :error = LinkSocket.connect(%{connect_info: %{}})

    expect(Link, :authentication, fn {:external_context, "token", "link"} -> {:ok, @context} end)
    expect(Link, :watch_credential, fn @context -> :ok end)
    expect(Link, :credential_active?, fn @context -> true end)
    expect(Link, :open_events, fn @context -> {:ok, @events} end)

    assert {:ok, @context} = LinkSocket.connect(%{connect_info: %{auth_token: "token"}})
    assert {:ok, @events} = LinkSocket.init(@context)
  end

  test "closes the transport when a credential is revoked between request and reply" do
    expect(Link, :credential_active?, fn @events -> true end)
    expect(Link, :handle_json, fn @events, "request" -> {:ok, "reply"} end)
    expect(Link, :credential_active?, fn @events -> false end)

    assert {:stop, :normal, @events} = LinkSocket.handle_in({"request", opcode: :text}, @events)
    assert {:stop, :normal, @events} = LinkSocket.handle_in({"request", opcode: :binary}, @events)

    expect(Link, :close_events, fn @events -> :ok end)
    assert :ok = LinkSocket.terminate(:normal, @events)
  end

  test "forwards encodable events and protects the stream after revocation" do
    stub(Link, :credential_active?, fn @events -> true end)
    expect(Link, :event_json, fn @events, @message -> {:error, :unknown_stream} end)
    assert {:ok, @events} = LinkSocket.handle_info(@message, @events)

    expect(Link, :event_json, fn @events, @message -> {:ok, "event"} end)
    assert {:push, {:text, "event"}, @events} = LinkSocket.handle_info(@message, @events)

    expect(Link, :credential_active?, fn @events -> false end)
    assert {:stop, :normal, @events} = LinkSocket.handle_info(@message, @events)
    assert {:stop, :normal, @events} = LinkSocket.handle_info(:link_credential_revoked, @events)
  end

  test "marks the socket for closure if a watched credential is inactive when the socket starts" do
    expect(Link, :watch_credential, fn @context -> :ok end)
    expect(Link, :credential_active?, fn @context -> false end)

    assert {:ok, @context} = LinkSocket.init(@context)
    assert_received :link_credential_revoked
  end
end

Code.require_file("unit_mocks_test.exs", __DIR__)

defmodule JidokaAdmin.CapabilityLiveUnitTest do
  use ExUnit.Case, async: true

  import Mimic
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Jidoka.Agents
  alias JidokaAdmin.CapabilityLive
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @endpoint JidokaWeb.Endpoint
  @moduletag :unit

  setup :verify_on_exit!

  test "normalizes catalog filters and clamps a page beyond the last result" do
    query = String.duplicate("a", 160)
    options = %{"query" => query, "kind" => "action", "available" => false, "limit" => 20}

    expect(Agents, :authoring_options, fn actual, [] ->
      assert actual == Map.put(options, "offset", 180)
      {:ok, %{offset: 180, total: 21, items: []}}
    end)

    expect(Agents, :authoring_options, fn actual, [] ->
      assert actual == Map.put(options, "offset", 20)
      {:ok, %{offset: 20, total: 21, items: [entry()]}}
    end)

    {:noreply, socket} =
      CapabilityLive.handle_params(
        %{
          "q" => "  " <> query <> "suffix",
          "kind" => "action",
          "readiness" => "unavailable",
          "page" => "10"
        },
        "/admin/capabilities",
        mount()
      )

    document = document(socket)
    assert text(document, "#admin-capability-count") == "21–21 of 21"
    assert text(document, "#admin-capability-entries tr td") =~ "Unavailable"
    assert [href] = attributes(document, "#admin-capability-entries a", "href")

    assert URI.decode_query(URI.parse(href).query) ==
             %{
               "q" => query,
               "kind" => "action",
               "readiness" => "unavailable",
               "page" => "2",
               "id" => "fixture/search",
               "vsn" => "2"
             }

    {:noreply, patched} = CapabilityLive.handle_event("page", %{"page" => "2x"}, socket)
    assert {:live, :patch, %{to: path}} = patched.redirected

    assert URI.decode_query(URI.parse(path).query) == %{
             "q" => query,
             "kind" => "action",
             "readiness" => "unavailable"
           }
  end

  test "clears invalid filters and shows an empty catalog result" do
    expect(Agents, :authoring_options, fn %{"query" => "", "limit" => 20, "offset" => 0} = options,
                                          [] ->
      assert map_size(options) == 3
      {:ok, %{offset: 0, total: 0, items: []}}
    end)

    {:noreply, socket} =
      CapabilityLive.handle_params(
        %{"q" => <<255>>, "kind" => "invalid", "readiness" => "invalid", "page" => "0"},
        "/admin/capabilities",
        mount()
      )

    assert text(document(socket), "#admin-capability-empty") =~ "No matching capabilities"

    {:noreply, patched} =
      CapabilityLive.handle_event(
        "filter",
        %{"catalog" => %{"q" => "  search ", "readiness" => "ready"}},
        socket
      )

    assert {:live, :patch, %{to: "/admin/capabilities?q=search&readiness=ready", kind: :replace}} =
             patched.redirected
  end

  test "renders the selected version's schemas and rejects an invalid version locally" do
    expect(Jidoka, :capability, fn {"fixture/search", 2} -> {:ok, entry()} end)
    params = %{"id" => "fixture/search", "vsn" => "2", "kind" => "action"}

    {:noreply, socket} = CapabilityLive.handle_params(params, "/admin/capabilities", mount())
    document = document(socket)
    assert text(document, "#admin-capability-details code") == "fixture/search"
    assert text(document, "#admin-capability-details") =~ "Missing provider"
    assert Jason.decode!(text(document, "#admin-capability-input pre")) == %{"type" => "object"}
    assert Jason.decode!(text(document, "#admin-capability-output pre")) == %{"type" => "array"}

    {:noreply, socket} =
      CapabilityLive.handle_params(%{params | "vsn" => "0"}, "/admin/capabilities", socket)

    document = document(socket)

    assert text(document, "#admin-capability-missing") =~ "This ID and version"
    assert ["/admin/capabilities?kind=action"] = attributes(document, "main a", "href")
  end

  defp entry do
    %{
      "id" => "fixture/search",
      "vsn" => 2,
      "kind" => "action",
      "label" => "Search",
      "tags" => ["fixture"],
      "assignable_to_agent" => true,
      "workbench_testable" => false,
      "readiness" => %{"available" => false, "reasons" => ["missing_provider"]},
      "input_schema" => %{"type" => "object"},
      "output_schema" => %{"type" => "array"}
    }
  end

  defp mount do
    socket = %Socket{
      assigns: %{__changed__: %{}, live_action: :capabilities, flash: %{}},
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }

    {:ok, socket} = CapabilityLive.mount(%{}, %{}, socket)
    socket
  end

  defp document(socket) do
    render_component(&CapabilityLive.render/1, socket.assigns) |> LazyHTML.from_fragment()
  end

  defp text(document, selector) do
    document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()
  end

  defp attributes(document, selector, name) do
    document |> LazyHTML.query(selector) |> LazyHTML.attribute(name)
  end
end

defmodule JidokaAdmin.CapabilityLive do
  @moduledoc false
  use Phoenix.LiveView

  alias Jidoka.{Agents, UI}
  alias JidokaAdmin.Layouts

  @page_size 20
  @types ~w(action agent atom flow model plugin profile schema skill)

  @impl true
  def mount(_params, _session, socket) do
    {:ok, stream_configure(socket, :capabilities, dom_id: &entry_dom_id/1)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = filters(params)
    page = positive_integer(params["page"]) || 1
    socket = assign(socket, page_title: "Capability catalog", filters: filters, page: page)

    socket =
      if Map.has_key?(params, "id") do
        assign(socket, detail: entry(params))
      else
        load_list(socket, filters, page)
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("filter", %{"catalog" => values}, socket) when is_map(values) do
    {:noreply,
     push_patch(socket,
       to: JidokaAdmin.Routes.path(socket, path(filters(values), 1)),
       replace: true
     )}
  end

  def handle_event("page", %{"page" => value}, socket) do
    page = positive_integer(value) || 1

    {:noreply,
     push_patch(socket, to: JidokaAdmin.Routes.path(socket, path(socket.assigns.filters, page)))}
  end

  defp load_list(socket, filters, page) do
    options =
      %{"query" => filters["q"], "limit" => @page_size, "offset" => (page - 1) * @page_size}
      |> put_filter("kind", filters["kind"])
      |> put_filter("available", availability(filters["readiness"]))

    {:ok, results} = Agents.authoring_options(options, [])
    last_page = max(1, ceil_div(results.total, @page_size))

    if page > last_page do
      load_list(socket, filters, last_page)
    else
      socket
      |> assign(
        detail: nil,
        page: page,
        form: to_form(filters, as: :catalog),
        types: Enum.map(@types, &{String.capitalize(&1), &1}),
        count: results.total,
        range: "#{results.offset + 1}–#{results.offset + length(results.items)}",
        pages: last_page
      )
      |> stream(:capabilities, results.items, reset: true)
    end
  end

  defp put_filter(options, _key, value) when value in ["", nil], do: options
  defp put_filter(options, key, value), do: Map.put(options, key, value)

  defp availability("ready"), do: true
  defp availability("unavailable"), do: false
  defp availability(_), do: nil

  defp filters(params) do
    %{
      "q" => search_text(params["q"]),
      "kind" => if(params["kind"] in @types, do: params["kind"], else: ""),
      "readiness" =>
        if(params["readiness"] in ~w(ready unavailable), do: params["readiness"], else: "")
    }
  end

  defp search_text(text) when is_binary(text) and byte_size(text) <= 640 do
    if String.valid?(text), do: text |> String.trim() |> String.slice(0, 160), else: ""
  end

  defp search_text(_), do: ""

  defp entry(%{"id" => id, "vsn" => raw_vsn}) when is_binary(id) and byte_size(id) in 1..512 do
    case positive_integer(raw_vsn) do
      nil -> {:error, :unknown_capability}
      vsn -> Jidoka.capability({id, vsn})
    end
  end

  defp entry(_), do: {:error, :unknown_capability}

  defp positive_integer(value) when is_integer(value) and value in 1..999_999_999, do: value

  defp positive_integer(value) when is_binary(value) and byte_size(value) in 1..9 do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> integer
      _ -> nil
    end
  end

  defp positive_integer(_), do: nil

  defp ceil_div(dividend, divisor), do: div(dividend + divisor - 1, divisor)

  defp path(filters, page, entry \\ nil) do
    query =
      Enum.reject(filters, fn {_key, value} -> value == "" end) ++
        if(page > 1, do: [{"page", page}], else: []) ++
        if(entry, do: [{"id", entry["id"]}, {"vsn", entry["vsn"]}], else: [])

    if query == [],
      do: "/admin/capabilities",
      else: "/admin/capabilities?" <> URI.encode_query(Enum.sort(query))
  end

  defp entry_dom_id(entry) do
    id = Base.url_encode64(entry["id"], padding: false)
    "capability-#{id}-#{entry["vsn"]}"
  end

  attr :status, :map, required: true

  defp readiness(assigns) do
    ~H"""
    <UI.Badge.badge tone={if(@status["available"], do: "success", else: "warning")}>
      {if(@status["available"], do: "Ready", else: "Unavailable")}
    </UI.Badge.badge>
    """
  end

  defp yes_no(true), do: "Yes"
  defp yes_no(_), do: "No"
end

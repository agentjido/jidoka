defmodule JidokaAdmin.ContextLive do
  @moduledoc false
  use Phoenix.LiveView

  alias Jidoka.UI
  alias JidokaAdmin.{Contexts, Layouts}

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(:query, params) |> refresh()}
  end

  @impl true
  def handle_event("refresh", _params, socket), do: {:noreply, refresh(socket)}

  def handle_event("filter-instances", %{"fleet" => fields}, socket) when is_map(fields) do
    path = JidokaAdmin.Traces.path(:runtime, Contexts.instance_filters(fields))
    {:noreply, push_patch(socket, to: JidokaAdmin.Routes.path(socket, path))}
  end

  def handle_event("compare", %{"compare" => %{"from" => from, "to" => to}}, socket) do
    path =
      JidokaAdmin.Traces.path(:agents, agent: socket.assigns.query["agent"], from: from, to: to)

    {:noreply, push_patch(socket, to: JidokaAdmin.Routes.path(socket, path))}
  end

  @impl true
  def handle_async({:check, page}, {:ok, result}, socket) do
    {:noreply, put_check_panels(socket, page, result)}
  end

  def handle_async({:check, page}, {:exit, _reason}, socket) do
    {:noreply, put_check_panels(socket, page, {:error, :unavailable})}
  end

  defp refresh(socket) do
    page = socket.assigns.live_action
    panels = Contexts.load(page, socket.assigns.query)
    params = Enum.find_value(panels, %{}, fn panel -> get_in(panel, [:comparison, :params]) end)

    Enum.reduce(panels, socket, &stream_panel(&2, &1))
    |> assign(
      page_title: Keyword.fetch!(Contexts.pages(), page),
      refreshed_at: DateTime.utc_now(),
      compare_form: to_form(params, as: :compare),
      fleet_form: to_form(Contexts.instance_filters(socket.assigns.query), as: :fleet),
      panels: Enum.map(panels, &Map.delete(&1, :rows))
    )
    |> check(page)
  end

  defp check(socket, page) when page in [:inference, :storage] do
    if Contexts.check?(page) do
      socket = put_check_panels(socket, page, :pending)

      start_check(socket, page)
    else
      put_check_panels(socket, page, {:ok, %{enabled: false}})
    end
  end

  defp check(socket, _page), do: assign(socket, :check_panels, [])

  defp start_check(socket, page) do
    if connected?(socket) do
      socket
      |> cancel_async({:check, page})
      |> start_async({:check, page}, fn -> Contexts.check(page) end)
    else
      socket
    end
  end

  defp put_check_panels(socket, page, result) do
    panels = Contexts.check_panels(page, result)

    Enum.reduce(panels, socket, &stream_panel(&2, &1))
    |> assign(:check_panels, Enum.map(panels, &Map.delete(&1, :rows)))
  end

  defp panels(panels, []), do: panels

  defp panels(panels, [check | _] = checks) do
    after_id = if check.id == :scan, do: :inference_config, else: :object_storage

    Enum.flat_map(panels, fn panel ->
      if panel.id == after_id, do: [panel | checks], else: [panel]
    end)
  end

  defp stream_panel(socket, panel) do
    rows = for {cells, id} <- Enum.with_index(panel.rows), do: %{id: id, cells: cells}
    stream(socket, panel.id, rows, reset: true)
  end

  attr :value, :any, required: true
  attr :prefix, :string, default: nil

  defp cell(%{value: {:patch, path, label}} = assigns) do
    assigns =
      assign(assigns,
        path: JidokaAdmin.Routes.path(%{admin_prefix: assigns.prefix}, path),
        label: label
      )

    ~H"""
    <UI.Navigation.link patch={@path}>{@label}</UI.Navigation.link>
    """
  end

  defp cell(%{value: {:navigate, path, label}} = assigns) do
    assigns =
      assign(assigns,
        path: JidokaAdmin.Routes.path(%{admin_prefix: assigns.prefix}, path),
        label: label
      )

    ~H"""
    <UI.Navigation.link navigate={@path}>{@label}</UI.Navigation.link>
    """
  end

  defp cell(assigns) do
    ~H"""
    {@value}
    """
  end
end

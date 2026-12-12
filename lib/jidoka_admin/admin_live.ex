defmodule JidokaAdmin.AdminLive do
  @moduledoc false
  use Phoenix.LiveView

  alias Jidoka.{Agents, Onboarding, Runtime, Storage, System, UI}
  alias JidokaAdmin.Layouts

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :operator_id, Jidoka.operator_id())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    id =
      case params["session"] do
        id when is_binary(id) and byte_size(id) in 1..255 -> id
        _invalid -> nil
      end

    {:noreply, socket |> assign(:requested_session, id) |> load_page()}
  end

  @impl true
  def handle_event("refresh", _params, socket), do: {:noreply, load_page(socket)}

  def handle_event("activate-operator", _params, %{assigns: %{live_action: :operator}} = socket) do
    socket =
      with {:ok, %{saved_definition_version: version}} <- socket.assigns.operator_status,
           {:ok, _result} <- Jidoka.activate_operator(version) do
        put_flash(socket, :info, "Operator is active.")
      else
        {:error, :chat_turn_in_progress} ->
          put_flash(socket, :error, "A chat turn is in progress. Try again when it ends.")

        {:error, _reason} ->
          put_flash(socket, :error, "Could not activate Operator. Check the current revision.")
      end

    {:noreply, load_page(socket)}
  end

  def handle_event("reset-operator", _params, %{assigns: %{live_action: :operator}} = socket) do
    socket =
      with {:ok, %{saved: %{stream_version: expected}}} <- socket.assigns.operator_version,
           {:ok, revision} <- Jidoka.reset_operator(expected) do
        put_flash(
          socket,
          :info,
          "Operator base settings saved in revision #{revision.definition_version}."
        )
      else
        {:error, {:agent_stream_conflict, _version}} ->
          put_flash(socket, :error, "The saved revision changed. Review it and try again.")

        {:error, _reason} ->
          put_flash(socket, :error, "Could not reset the Operator.")
      end

    {:noreply, load_page(socket)}
  end

  def handle_event(
        "select-session",
        %{"session" => %{"id" => id}},
        %{assigns: %{live_action: :operator}} = socket
      )
      when is_binary(id) and byte_size(id) in 1..255 do
    {:noreply, push_patch(socket, to: JidokaAdmin.Routes.path(socket, session_path(id)))}
  end

  def handle_event(event, _params, socket)
      when event in ["activate-operator", "reset-operator", "select-session"],
      do: {:noreply, socket}

  defp load_page(%{assigns: %{live_action: :index}} = socket) do
    runtime = Runtime.configuration_status()

    assign(socket,
      page_title: "Overview",
      refreshed_at: DateTime.utc_now(),
      owner_setup: owner_setup(Onboarding.status(nil)),
      runtime_running?: runtime.runtime_running?,
      reply_worker_running?: runtime.reply_worker_running?,
      upgrade_status: System.upgrade_status().status,
      storage_target: Storage.target(),
      definitions: Agents.definition_counts()
    )
  end

  defp load_page(%{assigns: %{live_action: :operator}} = socket) do
    socket
    |> assign(
      page_title: "Operator",
      operator_status: Jidoka.agent_runtime_status(socket.assigns.operator_id),
      operator_version: Jidoka.operator_version()
    )
    |> load_trace()
  end

  defp load_trace(socket) do
    sessions = Jidoka.recent_operator_sessions()

    id =
      case {socket.assigns.requested_session, sessions} do
        {nil, {:ok, [%{id: latest} | _]}} -> latest
        {selected, _} -> selected
      end

    trace = if id, do: Jidoka.operator_session_trace(id)

    entries =
      case trace do
        {:ok, trace} -> trace.entries
        _ -> []
      end

    socket
    |> assign(
      sessions: sessions,
      session_form: to_form(%{"id" => id}, as: :session),
      session_options: session_options(sessions, id),
      session_trace: trace,
      trace_empty?: entries == []
    )
    |> stream(:trace_entries, entries, reset: true)
  end

  defp owner_setup({:ok, %{completed?: true}}), do: "Complete"
  defp owner_setup({:ok, %{owner_registered?: true}}), do: "In progress"
  defp owner_setup({:ok, _state}), do: "Unclaimed"
  defp owner_setup({:error, _reason}), do: "Unavailable"

  defp session_path(id), do: "/admin/operator?" <> URI.encode_query(%{"session" => id})

  defp session_options({:ok, sessions}, id) do
    options =
      Enum.map(sessions, fn %{id: id, at: at} ->
        {"#{trace_time(at)} · #{String.slice(id, -8, 8)}", id}
      end)

    if id && !List.keymember?(options, id, 1) do
      [{"Selected session", id} | options]
    else
      options
    end
  end

  defp session_options({:error, _reason}, _id), do: []

  defp trace_time(ms, format \\ "%Y-%m-%d %H:%M:%S UTC") do
    case DateTime.from_unix(ms, :millisecond) do
      {:ok, time} -> Calendar.strftime(time, format)
      {:error, _reason} -> "—"
    end
  end
end

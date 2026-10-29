defmodule JidokaWeb.Admin.DashboardLive do
  @moduledoc false

  use JidokaWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Admin")
     |> assign(:current_scope, nil)
     |> load_dashboard()}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply,
     socket
     |> load_dashboard()
     |> put_flash(:info, "Admin data refreshed.")}
  end

  def handle_event(
        "actor-command",
        %{"actor" => actor_id, "command" => command},
        socket
      ) do
    result = run_actor_command(actor_id, command)
    socket = load_dashboard(socket)

    case result do
      {:ok, _actor} ->
        {:noreply, put_flash(socket, :info, command_success_message(actor_id, command))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, command_error_message(actor_id, reason))}
    end
  end

  def handle_event("actor-command", _params, socket) do
    {:noreply, put_flash(socket, :error, "The Actor command is invalid.")}
  end

  defp load_dashboard(socket) do
    health = Jidoka.system_health()

    case Jidoka.list_actors() do
      {:ok, actors} ->
        actors = Enum.sort_by(actors, &{String.downcase(&1.name), &1.id})

        socket
        |> assign(:health, health)
        |> assign(:actors, actors)
        |> assign(:actor_counts, actor_counts(actors))

      {:error, reason} ->
        socket
        |> assign(:health, health)
        |> assign(:actors, [])
        |> assign(:actor_counts, actor_counts([]))
        |> put_flash(:error, "Actors could not load: #{error_message(reason)}")
    end
  end

  defp run_actor_command(actor_id, "enable") do
    with {:ok, actor} <- Jidoka.get_actor(actor_id),
         do:
           Jidoka.enable_actor(actor_id,
             expected_stream_version: actor.stored.stream_version
           )
  end

  defp run_actor_command(actor_id, "disable") do
    with {:ok, actor} <- Jidoka.get_actor(actor_id),
         do:
           Jidoka.disable_actor(actor_id,
             expected_stream_version: actor.stored.stream_version
           )
  end

  defp run_actor_command(actor_id, "hibernate"), do: Jidoka.hibernate_actor(actor_id)
  defp run_actor_command(actor_id, "thaw"), do: Jidoka.thaw_actor(actor_id)
  defp run_actor_command(_actor_id, _command), do: {:error, :invalid_actor_command}

  defp actor_counts(actors) do
    %{
      total: length(actors),
      enabled: Enum.count(actors, & &1.stored.enabled),
      running: Enum.count(actors, &(&1.runtime.lifecycle == :running)),
      attention: Enum.count(actors, &(&1.status in [:pending, :unavailable]))
    }
  end

  defp command_available?(%{stored: %{enabled: false, definition_status: :ready}}, "enable"),
    do: true

  defp command_available?(%{stored: %{enabled: true}}, "disable"), do: true

  defp command_available?(
         %{
           stored: %{enabled: true, definition_status: :ready},
           runtime: %{lifecycle: lifecycle}
         },
         "hibernate"
       )
       when lifecycle in [:running, :dormant],
       do: true

  defp command_available?(
         %{
           stored: %{enabled: true, definition_status: :ready},
           runtime: %{lifecycle: :hibernated}
         },
         "thaw"
       ),
       do: true

  defp command_available?(_actor, _command), do: false

  defp health_value(map, key, default \\ "Unavailable")

  defp health_value(map, key, default) when is_map(map),
    do: Map.get(map, key, default)

  defp health_value(_map, _key, default), do: default

  defp status_label(value) when is_atom(value), do: value |> Atom.to_string() |> status_label()
  defp status_label(value) when is_binary(value), do: String.replace(value, "_", " ")
  defp status_label(_value), do: "unknown"

  defp status_class(value) when value in [:healthy, :running, "healthy", "ready"],
    do: "success"

  defp status_class(value) when value in [:degraded, :pending, :dormant, "degraded", "pending"],
    do: "warning"

  defp status_class(value) when value in [:saved, :hibernated],
    do: "info"

  defp status_class(_value), do: "danger"

  defp projection_status(storage) do
    case health_value(health_value(storage, :projection, %{}), :matches_replay, nil) do
      true -> :healthy
      false -> :unhealthy
      nil -> :unknown
    end
  end

  defp command_success_message(actor_id, command),
    do: "Actor #{actor_id} command completed: #{command}."

  defp command_error_message(actor_id, reason),
    do: "Actor #{actor_id} command failed: #{error_message(reason)}"

  defp error_message(error) when is_exception(error), do: Exception.message(error)
  defp error_message(reason) when is_binary(reason), do: reason
  defp error_message(reason), do: inspect(reason)
end

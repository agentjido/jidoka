defmodule JidokaWeb.AgentLive do
  use JidokaWeb, :live_view

  alias Jidoka.AgentView
  alias JidokaWeb.AgentLive.Form

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> stream_configure(:agents, dom_id: &"agent-#{&1.id}")
      |> assign(:page_title, "Agent library")
      |> assign(:presets, Form.presets())
      |> assign(:form, agent_form())
      |> assign(:greet_form, greet_form())
      |> assign(:agent_views, %{})
      |> load_agents()

    {:ok, socket}
  end

  @impl true
  def handle_event("validate", %{"agent" => params}, socket) do
    form =
      params
      |> Form.changeset()
      |> Map.put(:action, :validate)
      |> to_form(as: :agent)

    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("create", %{"agent" => params}, socket) do
    result =
      with {:ok, request} <- Form.request(params) do
        Jidoka.create_agent(request)
      end

    case result do
      {:ok, agent} ->
        socket =
          socket
          |> put_flash(:info, "#{agent.name} is stored in the topology.")
          |> assign(:form, agent_form())
          |> load_agents()

        {:noreply, socket}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :agent))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("create-preset", %{"id" => id}, socket) do
    with {:ok, request} <- Form.preset_request(id),
         {:ok, agent} <- Jidoka.create_agent(request) do
      socket =
        socket
        |> put_flash(:info, "#{agent.name} is stored in the topology.")
        |> load_agents()

      {:noreply, socket}
    else
      {:error, :unknown_agent_preset} ->
        {:noreply, put_flash(socket, :error, "Unknown Agent preset.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event(
        "greet",
        %{"greet" => %{"agent_id" => agent_id, "message" => message}},
        socket
      ) do
    case Jidoka.call(agent_id, "agent.greet", %{"message" => String.trim(message)}) do
      {:ok, agent} ->
        with %AgentView{} = view <- socket.assigns.agent_views[agent_id],
             {:ok, view} <- AgentView.apply_agent(view, agent) do
          {:noreply,
           socket
           |> assign(:agent_views, Map.put(socket.assigns.agent_views, agent_id, view))
           |> stream_insert(:agents, view)}
        else
          nil -> {:noreply, put_flash(socket, :error, "Agent view is unavailable.")}
          {:error, reason} -> {:noreply, put_flash(socket, :error, error_message(reason))}
        end

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp load_agents(socket) do
    case Jidoka.list_agents() do
      {:ok, agents} ->
        socket
        |> assign(:agent_count, length(agents))
        |> assign(:agent_ids, MapSet.new(agents, & &1.id))
        |> assign(:agent_views, Map.new(agents, &{&1.id, &1}))
        |> assign(:agents_empty?, agents == [])
        |> stream(:agents, agents, reset: true)

      {:error, reason} ->
        socket
        |> assign(:agent_count, 0)
        |> assign(:agent_ids, MapSet.new())
        |> assign(:agent_views, %{})
        |> assign(:agents_empty?, true)
        |> stream(:agents, [], reset: true)
        |> put_flash(:error, error_message(reason))
    end
  end

  defp agent_form, do: to_form(Form.changeset(), as: :agent)

  defp greet_form do
    %{"agent_id" => "", "message" => "Hello, Jidoka."}
    |> to_form(as: :greet)
  end

  defp error_message(error) when is_exception(error), do: Exception.message(error)
  defp error_message(reason), do: "Agent operation failed: #{inspect(reason)}"

  defp preset_accent("alice"),
    do: "from-violet-500/20 to-indigo-500/5 text-violet-700 dark:text-violet-300"

  defp preset_accent("bob"),
    do: "from-cyan-500/20 to-sky-500/5 text-cyan-700 dark:text-cyan-300"

  defp preset_accent("charlie"),
    do: "from-amber-500/20 to-orange-500/5 text-amber-700 dark:text-amber-300"
end

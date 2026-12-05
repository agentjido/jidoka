defmodule JidokaWeb.ActionWorkbenchLive do
  @moduledoc false

  use JidokaWeb, :live_view

  import JidokaWeb.AgentWorkbenchLive.Components

  alias Jidoka.UI

  @impl true
  def mount(_params, _session, socket) do
    actions = Enum.filter(Link.agents(:actions), & &1["workbench_testable"])

    socket =
      socket
      |> assign(:page_title, "Action workbench")
      |> assign(:actions, actions)
      |> assign(:agents, agents())
      |> assign(:selected_action, nil)
      |> assign(:usage, [])
      |> assign(:runner_form, runner_form(nil))
      |> assign(:run_result, nil)
      |> stream(:actions, actions, dom_id: &action_dom_id/1)
      |> stream(:usage, [], dom_id: &usage_dom_id/1)

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    action = action_for_slug(socket.assigns.actions, params["action"])
    action = action || List.first(socket.assigns.actions)
    usage = action_usage(action, socket.assigns.agents)

    {:noreply,
     socket
     |> assign(:selected_action, action)
     |> assign(:usage, usage)
     |> assign(:runner_form, runner_form(action))
     |> assign(:run_result, nil)
     |> stream(:usage, usage, reset: true, dom_id: &usage_dom_id/1)}
  end

  @impl true
  def handle_event(
        "run-action",
        %{"runner" => %{"input" => input_json, "state" => state_json}},
        %{assigns: %{selected_action: action}} = socket
      )
      when is_map(action) do
    with {:ok, input} <- decode_json_object(input_json, "Action input"),
         {:ok, state} <- decode_json_object(state_json, "State before"),
         {:ok, result} <-
           Link.agents(
             {:test_action, %{"id" => action["id"], "vsn" => action["vsn"]}, input, state}
           ) do
      {:noreply,
       socket
       |> assign(:runner_form, runner_form(input_json, state_json))
       |> assign(:run_result, result)
       |> put_flash(:info, "Action completed in memory.")}
    else
      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:runner_form, runner_form(input_json, state_json))
         |> assign(:run_result, nil)
         |> put_flash(:error, error_message(reason))}
    end
  end

  def handle_event("run-action", _params, socket) do
    {:noreply, put_flash(socket, :error, "Select an Action before you run a test.")}
  end

  defp agents do
    case Link.agents(:list) do
      {:ok, agents} -> agents
      {:error, _reason} -> []
    end
  end

  defp action_for_slug(actions, slug) when is_binary(slug) do
    Enum.find(actions, &(action_slug(&1) == slug))
  end

  defp action_for_slug(_actions, _slug), do: nil

  defp action_usage(nil, _agents), do: []

  defp action_usage(action, agents) do
    ref = action["key"]

    Enum.flat_map(agents, fn agent ->
      routes =
        agent.document["definition"]["definition"]["routes"]
        |> Enum.filter(&(&1["handler"]["target"] == ref))
        |> Enum.map(& &1["path"])

      if routes == [],
        do: [],
        else: [%{id: agent.id, name: agent.document["name"], status: :saved, routes: routes}]
    end)
  end

  defp runner_form(nil), do: runner_form("{}", "{}")

  defp runner_form(action) do
    runner_form(
      action |> default_input() |> encode_json(),
      action |> default_state() |> encode_json()
    )
  end

  defp runner_form(input, state) do
    to_form(%{"input" => input, "state" => state}, as: :runner)
  end

  defp default_input(%{"input_schema" => %{"properties" => properties}})
       when is_map(properties) do
    Map.new(properties, fn {field, schema} ->
      value =
        if Map.has_key?(schema, "default"), do: schema["default"], else: sample(schema["type"])

      {field, value}
    end)
  end

  defp default_input(_action), do: %{}

  defp default_state(%{"state_requirements" => %{"reads" => reads}}) when is_map(reads) do
    Map.new(reads, fn {field, types} -> {field, sample(List.first(types), field)} end)
  end

  defp default_state(_action), do: %{}

  defp sample("integer"), do: 1
  defp sample("number"), do: 1
  defp sample("boolean"), do: true
  defp sample("array"), do: []
  defp sample("object"), do: %{}
  defp sample(_type), do: ""

  defp sample("integer", _field), do: 0
  defp sample("number", _field), do: 0
  defp sample("boolean", _field), do: false
  defp sample("array", _field), do: []
  defp sample("object", _field), do: %{}
  defp sample(_type, "label"), do: "Workbench Agent"
  defp sample(_type, _field), do: ""

  defp decode_json_object(json, label) do
    case Jason.decode(json) do
      {:ok, value} when is_map(value) -> {:ok, value}
      {:ok, _other} -> {:error, "#{label} must be one JSON object."}
      {:error, error} -> {:error, "#{label} is not valid JSON: #{Exception.message(error)}"}
    end
  end

  defp error_message(error) when is_exception(error), do: Exception.message(error)
  defp error_message(reason) when is_binary(reason), do: reason
  defp error_message(reason), do: "Action test failed: #{inspect(reason)}"

  defp encode_json(value), do: Jason.encode!(value, pretty: true)

  defp schema_properties(%{"input_schema" => %{"properties" => properties}})
       when is_map(properties),
       do: Enum.sort_by(properties, &elem(&1, 0))

  defp schema_properties(_action), do: []

  defp requirements(action, kind) do
    action
    |> Map.get("state_requirements", %{})
    |> Map.get(kind, %{})
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp refinements(action) do
    action
    |> Map.get("state_requirements", %{})
    |> Map.get("write_refinements", %{})
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp action_slug(%{"id" => id, "vsn" => vsn}) do
    slug =
      case String.split(id, "/") do
        ["actions", slug, _version] -> slug
        _other -> Base.url_encode64(id, padding: false)
      end

    if vsn == 1, do: slug, else: "#{slug}-v#{vsn}"
  end

  defp action_path(assigns, action),
    do: JidokaWeb.path(assigns, ~p"/actions/#{action_slug(action)}")

  defp action_dom_id(action), do: "action-#{action_slug(action)}"
  defp usage_dom_id(agent), do: "action-usage-#{agent.id}"
end

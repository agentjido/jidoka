defmodule JidokaAdmin.DiagnosticsLive do
  @moduledoc false
  use Phoenix.LiveView

  alias Jidoka.{Chat, UI}

  alias JidokaAdmin.{
    DiagnosticDownload,
    DiagnosticReport,
    Layouts,
    TracePayload,
    Traces,
    TurnTimeline
  }

  @titles %{
    sessions: "Headless sessions",
    traces: "Agent traces",
    failures: "Failure and retry inbox",
    find: "Find by ID",
    access: "Link access inspector",
    diagnostics: "Diagnostic export"
  }

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(:query, params)
     |> subscribe(trace_target(socket.assigns.live_action, params))
     |> refresh()}
  end

  @impl true
  def handle_info(:chat_trace_changed, %{assigns: %{trace_target: :recent}} = socket) do
    {:noreply, refresh(socket)}
  end

  def handle_info({:chat_trace_changed, id, _stage}, %{assigns: %{trace_target: id}} = socket) do
    {:noreply, refresh(socket)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("refresh", _input, socket), do: {:noreply, refresh(socket)}

  def handle_event("find", %{"lookup" => %{"id" => id}}, socket) do
    {:noreply,
     push_patch(socket, to: JidokaAdmin.Routes.path(socket, Traces.path(:find, id: clean(id))))}
  end

  def handle_event("preview", %{"export" => %{"turn" => turn}}, socket) do
    {:noreply,
     push_patch(socket,
       to: JidokaAdmin.Routes.path(socket, Traces.path(:diagnostics, turn: clean(turn)))
     )}
  end

  def handle_event(
        "inspect-grant",
        %{"grant" => fields},
        %{assigns: %{live_action: :access}} = socket
      ) do
    id = clean(fields["credential"])
    operation = clean(fields["operation"])
    target = clean(fields["target"])

    {:noreply,
     push_patch(socket,
       to:
         JidokaAdmin.Routes.path(
           socket,
           Traces.path(:access, credential: id, operation: operation, target: target)
         )
     )}
  end

  defp refresh(socket) do
    page = socket.assigns.live_action
    params = socket.assigns.query

    socket
    |> assign(page_title: Map.fetch!(@titles, page))
    |> load(page, params)
  end

  defp load(socket, :sessions, params) do
    agents =
      case Jidoka.Agents.list() do
        {:ok, rows} -> Enum.map(rows, & &1.id)
        _error -> []
      end

    agent = clean(params["agent"]) || List.first(agents)

    {sessions, next} =
      case Jidoka.Runtime.headless_sessions(agent, after: params["after"]) do
        {:ok, page} -> {page.sessions, page.next}
        _error -> {[], nil}
      end

    socket
    |> assign(session_agents: agents, session_agent: agent, session_next: next)
    |> stream(:headless_sessions, sessions, reset: true)
  end

  defp load(socket, :traces, params) do
    case {clean(params["turn"]), clean(params["session"])} do
      {turn, _session} when is_binary(turn) ->
        load_turn(socket, turn)

      {_turn, session} when is_binary(session) ->
        load_session(socket, session)

      _else ->
        {filter, label} = turn_filter(params)
        load_turns(socket, filter, label)
    end
  end

  defp load(socket, :failures, _params),
    do: load_turns(socket, :failures, "Failed and delayed Turns")

  defp load(socket, :find, params) do
    id = clean(params["id"])

    assign(socket,
      lookup_id: id,
      lookup: if(id, do: Traces.lookup(id), else: []),
      lookup_form: to_form(%{"id" => id}, as: :lookup)
    )
  end

  defp load(socket, :access, params) do
    id = clean(params["credential"])
    operation = clean(params["operation"])
    target = clean(params["target"])
    credentials = JidokaLink.inspect_managed_credentials()

    selected =
      if id && operation do
        JidokaLink.inspect_grant(id, operation, target)
      end

    assign(socket,
      credentials: credentials,
      operations: JidokaLink.inspect_grant_operations(),
      grant_result: selected,
      grant_form:
        to_form(%{"credential" => id, "operation" => operation, "target" => target}, as: :grant)
    )
  end

  defp load(socket, :diagnostics, params) do
    turn = clean(params["turn"])
    report = turn |> DiagnosticReport.build() |> Jason.encode!(pretty: true)

    assign(socket,
      export_form: to_form(%{"turn" => turn}, as: :export),
      preview: report,
      download_form: to_form(%{"preview" => DiagnosticDownload.sign(socket, report)}, as: :report)
    )
  end

  defp load_turn(socket, id) do
    result = Traces.turn(id)

    {trace, rows} =
      case result do
        {:ok, data} ->
          session = if data.session, do: Map.delete(data.session, :entries)

          {{:ok, %{work: data.work, session: session}},
           TurnTimeline.rows(data.events, data.work.state)}

        error ->
          {error, []}
      end

    socket
    |> assign(mode: :turn, trace: trace)
    |> put_trace_events({:turn, id}, rows)
  end

  defp load_session(socket, id) do
    {session, events} =
      case Traces.session(id) do
        {:ok, data} -> {{:ok, Map.delete(data, :entries)}, Traces.session_events(data)}
        error -> {error, []}
      end

    turn_rows = Traces.list({:session_id, id})

    socket
    |> assign(mode: :session, trace: session)
    |> put_turns(turn_rows, "Turns in this Session")
    |> put_trace_events({:session, id}, events)
  end

  defp put_trace_events(socket, key, events) do
    ids = Enum.map(events, & &1.id)
    old_ids = socket.assigns[:trace_event_ids] || []
    old_versions = socket.assigns[:trace_event_versions] || %{}
    versions = Map.new(events, &{&1.id, trace_version(&1)})
    update? = socket.assigns[:trace_stream_key] == key and List.starts_with?(ids, old_ids)

    changed =
      if update? do
        Enum.filter(events, fn event ->
          Map.get(old_versions, event.id) != Map.fetch!(versions, event.id)
        end)
      else
        events
      end

    socket
    |> assign(trace_stream_key: key, trace_event_ids: ids, trace_event_versions: versions)
    |> stream(:trace_events, changed, reset: !update?)
  end

  defp trace_version(%{call: number, members: events, active?: active?}),
    do: {number, active?, Enum.map(events, & &1.id)}

  defp trace_version(event), do: event.id

  defp load_turns(socket, filter, label) do
    socket
    |> assign(:mode, :list)
    |> put_turns(Traces.list(filter), label)
  end

  defp put_turns(socket, result, label) do
    {rows, limited?, unavailable?} =
      case result do
        {:ok, data} -> {data.rows, data.limited?, false}
        {:error, _reason} -> {[], false, true}
      end

    socket
    |> assign(
      turns_label: label,
      turns_empty?: rows == [],
      turns_limited?: limited?,
      turns_unavailable?: unavailable?
    )
    |> stream(:turns, rows, reset: true)
  end

  defp turn_filter(params) do
    case {clean(params["agent"]), clean(params["room"])} do
      {agent, _room} when is_binary(agent) -> {{:agent_id, agent}, "Turns for Agent #{agent}"}
      {_agent, room} when is_binary(room) -> {{:room_id, room}, "Turns for Room #{room}"}
      _other -> {:recent, "Recent Chat Turns"}
    end
  end

  defp trace_target(:traces, params), do: clean(params["turn"]) || :recent
  defp trace_target(:failures, _params), do: :recent
  defp trace_target(_page, _params), do: nil

  defp subscribe(socket, target) do
    previous = socket.assigns[:trace_target]

    if connected?(socket) and previous != target do
      if previous, do: Chat.unsubscribe_turn_events(previous)
      if target, do: Chat.subscribe_turn_events(target)
    end

    assign(socket, :trace_target, target)
  end

  defp clean(value) when is_binary(value) and byte_size(value) in 1..255 do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp clean(_value), do: nil

  defp time(value) do
    case from_trace_time(value) do
      {:ok, date} -> Calendar.strftime(date, "%Y-%m-%d %H:%M:%S.%f UTC")
      {:error, _reason} -> "—"
    end
  end

  defp iso_time(value) do
    case from_trace_time(value) do
      {:ok, date} -> DateTime.to_iso8601(date)
      {:error, _reason} -> nil
    end
  end

  defp from_trace_time(value) when is_integer(value), do: DateTime.from_unix(value, :millisecond)
  defp from_trace_time(_value), do: {:error, :missing}

  defp trace_source(%{sequence: sequence, stage: kind}) when is_integer(sequence),
    do: "Jido Session · Entry #{sequence} · #{kind}"

  defp trace_source(%{stage: stage})
       when stage in [:trigger_recorded, :scheduled_prompt, :reply_published, "reply_published"],
       do: "Jidoka Chat record · Room Signal type jido.chat.room.message"

  defp trace_source(%{stage: "submitted"}), do: "Jido Signal submission · jido.ai.request"
  defp trace_source(%{stage: "runtime_result"}), do: "Jido Turn result"

  defp trace_source(%{stage: stage, details: %{model_attempt_id: _id}})
       when stage in ~w(model_started model_context_ready model_finished),
       do: "Jido model telemetry"

  defp trace_source(%{stage: stage}) when stage in ~w(model_started model_finished),
    do: "Jido telemetry · [:jido, :action]"

  defp trace_source(%{stage: stage}) when stage in ~w(action_started action_finished),
    do: "Jido telemetry · [:jido, :ai, :tool]"

  defp trace_source(%{stage: "action_result"}),
    do: "Jido telemetry · [:jido, :ai, :tool, :result]"

  defp trace_source(%{stage: "model_request"}), do: "Jidoka Inference snapshot"

  defp trace_source(%{stage: "model_snapshot_finished"}), do: "Jidoka Inference snapshot"

  defp trace_source(%{stage: stage})
       when stage in ~w(model_provider_started model_provider_finished),
       do: "ReqLLM request telemetry"

  defp trace_source(%{stage: "link_write"}), do: "Jidoka Link"

  defp trace_source(%{stage: stage}) when stage in ~w(agent_ready session_saved),
    do: "Jidoka Runtime"

  defp trace_source(%{stage: stage})
       when stage in ~w(prepared retry_scheduled failed cancelled completed),
       do: "Jidoka Chat reply queue"

  defp trace_source(%{source: source}), do: source

  attr :id, :string, required: true
  attr :row, :map, required: true
  attr :access, :any, default: :standalone

  defp model_call(assigns) do
    ~H"""
    <li id={@id} class="jidoka-audit-event" data-model-call={@row.call}>
      <UI.Navigation.disclosure
        id={@id <> "-disclosure"}
        variant="section"
        class="jidoka-admin-model-call"
        open={@row.active?}
        data-running={if(@row.active?, do: "true")}
        summary_attrs={%{"aria-disabled" => if(@row.active?, do: "true")}}
        phx-hook=".ModelCall"
      >
        <:summary>
          <span class="jidoka-admin-model-call-header">
            <strong>Model call {@row.call}</strong>
            <code>{model_call_name(@row)}</code>
            <span class="jidoka-admin-model-call-metrics">
              <span :if={@row.duration_ms} data-call-duration={@row.duration_ms}>
                {model_call_duration(@row.duration_ms)}
              </span>
              <span :if={is_nil(@row.duration_ms) and !@row.active?}>Duration unavailable</span>
              <span data-call-actions={@row.action_count}>
                {@row.action_count} {if(@row.action_count == 1, do: "Action", else: "Actions")}
              </span>
              <UI.Badge.badge :if={@row.active?}>Running</UI.Badge.badge>
            </span>
          </span>
        </:summary>
        <div class="jidoka-event-meta">
          <time datetime={iso_time(@row.at)}>{time(@row.at)}</time>
        </div>
        <UI.Activity.timeline
          label={"Events for model call #{@row.call}"}
          class="jidoka-admin-model-call-events"
        >
          <%= for event <- @row.members do %>
            <.trace_event id={"trace_events-#{event.id}"} event={event} mode={:turn} access={@access} />
          <% end %>
        </UI.Activity.timeline>
      </UI.Navigation.disclosure>
    </li>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".ModelCall">
      export default {
        mounted() {
          this.el.addEventListener("click", event => {
            const summary = this.el.firstElementChild
            if (this.el.hasAttribute("data-running") && summary.contains(event.target)) {
              event.preventDefault()
            }
          })
        },
        beforeUpdate() {
          this.keepOpen = !this.el.hasAttribute("data-running") && this.el.open
        },
        updated() {
          this.el.open = this.el.hasAttribute("data-running") || this.keepOpen
        }
      }
    </script>
    """
  end

  defp model_call_name(%{name: name}) when is_binary(name), do: name
  defp model_call_name(%{active?: true}), do: "Model pending"
  defp model_call_name(_row), do: "Model unavailable"

  defp model_call_duration(ms) when ms < 1_000, do: "#{ms} ms"
  defp model_call_duration(ms), do: "#{Float.round(ms / 1_000, 1)} s"

  attr :id, :string, required: true
  attr :event, :map, required: true
  attr :mode, :atom, required: true
  attr :prefix, :string, default: nil
  attr :access, :any, default: :standalone

  defp trace_event(assigns) do
    ~H"""
    <UI.Activity.audit_event
      id={@id}
      data-stage={@event.stage}
      title={event_title(@event)}
      time={time(@event.at)}
      datetime={iso_time(@event.at)}
      actor={trace_source(@event)}
    >
      <:status>
        <UI.Badge.badge :if={@event.status}>{label(@event.status)}</UI.Badge.badge>
        <span :if={@event.duration_ms}>{@event.duration_ms} ms</span>
      </:status>
      <div class="grid gap-1">
        <p :if={@event.name} class="break-all"><code>{@event.name}</code></p>
        <UI.Navigation.link
          :if={
            @mode == :session and is_binary(@event.turn_id) and @event.source != "Headless Session"
          }
          patch={
            JidokaAdmin.Routes.path(
              %{admin_prefix: @prefix},
              Traces.path(:traces, turn: @event.turn_id)
            )
          }
        >
          <code class="break-all">{@event.turn_id}</code>
        </UI.Navigation.link>
        <.live_component
          :if={@event.payload}
          module={TracePayload}
          id={"#{@id}-payload"}
          source={@event.payload}
          access={@access}
        />
        <details :if={detail_rows(@event.details) != []}>
          <summary class="w-fit cursor-pointer">Event details</summary>
          <UI.Data.facts id={"#{@id}-facts"}>
            <:item :for={{name, value} <- detail_rows(@event.details)} label={name}>
              <span class="break-all">{value}</span>
            </:item>
          </UI.Data.facts>
        </details>
      </div>
    </UI.Activity.audit_event>
    """
  end

  defp event_title(%{stage: "ai_message", name: "assistant"}), do: "AI response"
  defp event_title(%{stage: "ai_message", name: "tool"}), do: "Action result"
  defp event_title(event), do: label(event.stage)

  defp label(nil), do: "—"
  defp label(:trigger_recorded), do: "Chat submitted"
  defp label(:scheduled_prompt), do: "Scheduled prompt queued"
  defp label("submitted"), do: "Agent Signal submitted"

  defp label(stage) when stage in [:reply_published, "reply_published"],
    do: "Chat reply published"

  defp label("ai_message"), do: "AI message"
  defp label("ai_model_attempt"), do: "Model attempt"
  defp label("model_context_ready"), do: "Model context prepared"
  defp label("model_snapshot_finished"), do: "Request snapshot capture"
  defp label("model_provider_started"), do: "Provider request started"
  defp label("model_provider_finished"), do: "Provider request finished"
  defp label("link_write"), do: "Link write outcome"
  defp label("ai_tool_attempt"), do: "Action attempt"
  defp label("action_started"), do: "Action span started"
  defp label("action_finished"), do: "Action span finished"
  defp label("action_result"), do: "Action outcome"
  defp label("runtime_result"), do: "Turn result received"
  defp label("session_saved"), do: "Turn Session saved"
  defp label("ai_request_outcome"), do: "AI request outcome"
  defp label(:tool_cycles), do: "Repeated Action batches"
  defp label(:retries), do: "Automatic retries"
  defp label(:call_id), do: "Call ID"
  defp label(:attempt_id), do: "Attempt ID"
  defp label(:request_id), do: "ReqLLM request ID"
  defp label(:model_attempt_id), do: "Model attempt ID"
  defp label(:time_to_first_chunk_ms), do: "Time to first chunk"
  defp label(:link_request_id), do: "Link request ID"
  defp label(:approval_id), do: "Approval ID"
  defp label(:activation_id), do: "Agent activation ID"
  defp label(:started_at_ms), do: "Started"
  defp label(value), do: Phoenix.Naming.humanize(value)

  defp detail_rows(details) do
    for {key, value} <- Enum.sort(details), not is_nil(value) do
      display =
        case key do
          key when key in [:retry_at, :started_at_ms] -> time(value)
          :time_to_first_chunk_ms -> "#{value} ms"
          _key -> value
        end

      {label(key), display}
    end
  end

  defp grant_message(:grant_matches), do: "The credential has the required grant for this target."

  defp grant_message(:forbidden),
    do: "The credential does not have the required grant for this target."

  defp grant_message(:invalid_input), do: "Enter the target ID for this operation."
  defp grant_message(:revoked), do: "The credential was revoked."
  defp grant_message(:expired), do: "The credential expired."
  defp grant_message(:binding_or_owner_inactive), do: "The binding or owner is inactive."
end

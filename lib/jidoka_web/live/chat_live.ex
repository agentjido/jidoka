defmodule JidokaWeb.ChatLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias JidokaLink.BrowserAuth

  alias JidokaWeb.Chat.{
    Attachments,
    Composer,
    Dictation,
    LuaCalls,
    Message,
    OperatorWork,
    Request,
    RichText,
    Room,
    Thread
  }

  alias JidokaWeb.Upgrade

  @operator_mention ~r/(?<![\p{L}\p{M}\p{N}_@.-])@op(?![\p{L}\p{M}\p{N}_@-]|\.[\p{L}\p{N}])/iu
  @reply_preview_bytes 16_000

  @impl true
  def mount(_params, _session, socket) do
    names = agent_names()
    operator = saved_operator(user(socket), names)
    limits = Link.chat(:attachment_limits)
    if connected?(socket), do: Link.system(:subscribe_to_upgrades)

    {:ok,
     socket
     |> assign(
       page_title: "Chat",
       upgrade_notice: Link.system(:upgrade_status).notification,
       room: nil,
       drafts: [],
       draft_revisions: %{},
       operator_panel: :auto,
       operator_starter?: false,
       operator_test_form: nil,
       operator_test_cursor: nil,
       operator_tests_empty?: true,
       operator_tests_error?: false,
       operator_test_timer: nil,
       operator_tests_running: MapSet.new(),
       operator_known_runs: MapSet.new(),
       room_subscription: nil,
       catalog_form: to_form(%{"terms" => ""}, as: :catalog),
       catalog_searched?: false,
       agent_names: names,
       agent_filter: to_form(%{"query" => ""}, as: :agents),
       agent_matches?: true,
       operator: operator,
       operator_skills: Link.chat(:operator_skills),
       sidebar_form: nil,
       sidebar_open?: false,
       full_message: nil,
       search_form: search_form(),
       search_results: nil,
       search_cursor: nil,
       root: nil,
       reply_statuses: [],
       reply_preview: nil,
       lua_calls: nil,
       lua_calls_open?: false,
       thread_id: nil,
       older: nil,
       room_cursor: nil,
       chats_cursor: nil,
       chats_error?: false,
       chat_start_key: Jido.Id.uuid7(),
       available_agents: [],
       member_form: to_form(%{"agent" => ""}, as: :member),
       group_form: to_form(%{"title" => ""}, as: :group),
       post_form: post_form()
     )
     |> stream_configure(:agents, dom_id: &("chat-agent-" <> &1.id))
     |> stream_agents()
     |> stream(:rooms, [])
     |> stream(:private_chats, [])
     |> stream(:messages, [])
     |> stream(:operator_tests, [], dom_id: &"operator-test-#{&1.id}")
     |> stream_configure(:search_hits, dom_id: &("search-" <> &1["message_id"]))
     |> stream(:search_hits, [])
     |> stream(:link_operations, [], dom_id: &("chat-link-" <> &1["id"]))
     |> allow_upload(:attachments, [{:accept, :any} | Map.to_list(limits)])
     |> Dictation.mount()
     |> load_rooms(nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    with {:ok, room_id} <- requested_room(socket, params["room"]),
         {:ok, changed} <- change_room(socket, room_id, params["thread"]) do
      changed = assign(changed, :operator_room_param, params["room"])

      {:noreply,
       changed
       |> select_sidebar_room(socket.assigns.room)
       |> maybe_prepare_operator_starter()}
    else
      {:error, _reason} -> {:noreply, missing_room(socket)}
    end
  end

  defp requested_room(%{assigns: %{live_action: :operator, operator: %{id: id}}} = socket, nil) do
    with {:ok, %{"room_id" => room_id}} <-
           chat_request(socket, "chat.rooms.open_dm", id, {:open_dm, id}),
         do: {:ok, room_id}
  end

  defp requested_room(%{assigns: %{live_action: :operator, operator: %{id: id}}} = socket, room) do
    case get_room(socket, room) do
      {:ok, %{kind: :dm, agents: [%{agent_id: ^id}]}} -> {:ok, room}
      _other -> {:error, :room_not_found}
    end
  end

  defp requested_room(%{assigns: %{live_action: :operator}}, _room),
    do: {:error, :agent_not_found}

  defp requested_room(_socket, room), do: {:ok, room}

  @impl true
  def handle_event("find-chat-agents", %{"agents" => %{"query" => query}}, socket)
      when is_binary(query) do
    form = to_form(%{"query" => String.slice(query, 0, 120)}, as: :agents)
    {:noreply, socket |> assign(:agent_filter, form) |> stream_agents()}
  end

  def handle_event("start-agent", _params, socket) do
    case socket.assigns do
      %{room: room, operator: %{id: _id}} ->
        if operator_conversation?(room) do
          {:noreply,
           socket
           |> assign(sidebar_open?: false, operator_panel: :auto)
           |> prepare_operator_starter("create")}
        else
          {:noreply,
           socket
           |> assign(:operator_starter?, true)
           |> push_patch(to: JidokaWeb.path(socket, ~p"/agents/operator"))}
        end

      _no_operator ->
        {:noreply, socket}
    end
  end

  def handle_event("operator-starter", %{"starter" => starter}, socket) do
    if operator_conversation?(socket.assigns.room),
      do: {:noreply, prepare_operator_starter(socket, starter)},
      else: {:noreply, socket}
  end

  def handle_event("show-operator-work", %{"open" => open}, socket)
      when open in ["true", "false"] do
    if operator_conversation?(socket.assigns.room) do
      {:noreply, assign(socket, :operator_panel, if(open == "true", do: :open, else: :closed))}
    else
      {:noreply, socket}
    end
  end

  def handle_event(
        "edit-agent-draft",
        %{"draft" => %{"version" => value} = fields},
        %{assigns: %{room: %{id: room}}} = socket
      )
      when is_binary(value) do
    result =
      with {version, ""} <- Integer.parse(value),
           do: Link.agents({:edit_draft, user(socket), room, fields["draft_id"], version, fields})

    {:noreply, draft_result(socket, result, "Draft updated.")}
  end

  def handle_event(
        "approve-agent-draft",
        %{"draft" => id, "version" => value},
        %{assigns: %{room: %{id: room}}} = socket
      )
      when is_binary(value) do
    result =
      with {version, ""} <- Integer.parse(value),
           do: Link.agents({:approve_draft, user(socket), room, id, version})

    socket = if match?({:ok, _approved}, result), do: refresh_agents(socket), else: socket

    message =
      case result do
        {:ok, saved} -> "Agent revision #{saved.definition_version} approved."
        _error -> nil
      end

    {:noreply, draft_result(socket, result, message)}
  end

  def handle_event(
        "review-latest-agent-revision",
        %{"draft" => id, "version" => value},
        %{assigns: %{room: %{id: room}}} = socket
      ) do
    result =
      with {version, ""} <- Integer.parse(value),
           do: Link.agents({:rebase_chat_revision, user(socket), room, id, version})

    {:noreply, draft_result(socket, result, "Review the updated proposal before you approve it.")}
  end

  def handle_event("open-operator-test", %{"agent" => agent}, %{assigns: %{room: room}} = socket) do
    with true <- operator_conversation?(room),
         {:ok, profile} <- Link.agents({:test_profile, user(socket), agent}) do
      test = %{
        id: Jido.Id.uuid7(),
        agent: agent,
        name: Map.get(socket.assigns.agent_names, agent, agent),
        revision: profile.revision,
        form: to_form(%{"input" => "", "expectation" => ""}, as: :test)
      }

      {:noreply, assign(socket, operator_test_form: test, operator_panel: :open)}
    else
      _unavailable -> {:noreply, operator_test_error(socket, :unsupported_test_agent)}
    end
  end

  def handle_event("open-operator-test-result", %{"id" => id}, %{assigns: %{room: room}} = socket) do
    with true <- operator_conversation?(room),
         {:ok, run} <- Link.agents({:get_chat_test, user(socket), room.id, id}) do
      {:noreply, show_operator_test(socket, run)}
    else
      _unavailable -> {:noreply, operator_test_error(socket, :test_run_not_found)}
    end
  end

  def handle_event("cancel-operator-test", _params, socket),
    do: {:noreply, assign(socket, :operator_test_form, nil)}

  def handle_event(
        "start-operator-test",
        %{"test" => fields},
        %{assigns: %{room: %{id: room}, operator_test_form: %{id: id} = form}} = socket
      ) do
    request = %{
      id: id,
      revision: form.revision,
      input: fields["input"],
      expectation: fields["expectation"]
    }

    case Link.agents({:start_chat_test, user(socket), room, form.agent, request}) do
      {:ok, run} ->
        {:noreply, socket |> assign(:operator_test_form, nil) |> show_operator_test(run)}

      {:error, reason} ->
        socket = assign(socket, :operator_test_form, %{form | form: to_form(fields, as: :test)})
        {:noreply, operator_test_error(socket, reason)}
    end
  end

  def handle_event(
        "rerun-operator-test",
        %{"draft" => id},
        %{assigns: %{room: %{id: room}}} = socket
      ) do
    with %{
           approved: true,
           approved_revision: revision,
           document: %{"id" => agent},
           proposal: %{"run_id" => source, "rerun_id" => retry}
         }
         when is_binary(source) and is_binary(retry) <-
           Enum.find(socket.assigns.drafts, &(&1.id == id)),
         request = %{id: retry, revision: revision, rerun_of: source},
         {:ok, run} <- Link.agents({:start_chat_test, user(socket), room, agent, request}) do
      {:noreply, show_operator_test(socket, run)}
    else
      {:error, reason} -> {:noreply, operator_test_error(socket, reason)}
      _unavailable -> {:noreply, operator_test_error(socket, :test_run_not_found)}
    end
  end

  def handle_event(
        "ask-operator-for-test-fix",
        %{"run" => id},
        %{assigns: %{room: %{id: room_id} = room}} = socket
      ) do
    with {:ok, %{status: :failed} = run} <-
           Link.agents({:get_chat_test, user(socket), room_id, id}),
         text =
           "Propose a fix for failed test #{run.id} of Agent #{run.agent_id}. Keep the same input for the rerun.",
         attrs = %{thread_id: nil, attachments: [], mentions: [], text: text},
         {:ok, _message} <- send_message(socket, room, attrs, "fix-test:" <> run.id) do
      {:noreply,
       socket
       |> assign(operator_panel: :auto, lua_calls_open?: false)
       |> reload_messages(room_id)}
    else
      _unavailable -> {:noreply, operator_test_error(socket, :test_run_not_found)}
    end
  end

  def handle_event("more-operator-tests", _params, socket) do
    case socket.assigns.operator_test_cursor do
      cursor when is_binary(cursor) ->
        {:noreply, load_operator_tests(socket, socket.assigns.room, cursor)}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("toggle-sidebar", _params, socket),
    do: {:noreply, update(socket, :sidebar_open?, &(!&1))}

  def handle_event("show-room-form", _params, socket), do: {:noreply, toggle_form(socket, :room)}

  def handle_event("create-room", %{"group" => %{"title" => title}}, socket) do
    case chat_request(socket, "chat.rooms.create", :self, {:create_room, title}) do
      {:ok, %{"room_id" => id}} ->
        {:noreply,
         socket
         |> assign(group_form: to_form(%{"title" => ""}, as: :group), sidebar_form: nil)
         |> push_patch(to: JidokaWeb.path(socket, ~p"/chat/#{id}"))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Enter a valid room name.")}
    end
  end

  def handle_event("open-agent-chat", %{"agent" => id}, socket) when is_binary(id),
    do: {:noreply, open_agent_dm(socket, id)}

  def handle_event("start-private-chat", %{"agent" => agent, "retry" => retry}, socket) do
    with %{private_chat: %{agent_id: ^agent}} <- socket.assigns.room,
         {:ok, %{"room_id" => id}} <-
           chat_request(socket, "chat.start", agent, {:start, agent, retry}) do
      {:noreply, push_patch(socket, to: new_private_path(socket.assigns, id))}
    else
      _other -> {:noreply, put_flash(socket, :error, "A new Chat could not be started.")}
    end
  end

  def handle_event("validate-dictation", _params, socket), do: {:noreply, socket}

  def handle_event("begin-dictation", params, socket), do: Dictation.begin(socket, params)

  def handle_event("cancel-dictation", %{"id" => id}, socket),
    do: {:noreply, Dictation.cancel(socket, id)}

  def handle_event("validate-post", %{"post" => params}, socket),
    do: {:noreply, assign(socket, post_form: to_form(params, as: :post))}

  def handle_event("remove-attachment", %{"ref" => ref}, socket) do
    if Enum.any?(socket.assigns.uploads.attachments.entries, &(&1.ref == ref && !&1.cancelled?)) do
      {:noreply, cancel_upload(socket, :attachments, ref)}
    else
      {:noreply, socket}
    end
  end

  def handle_event(
        "post",
        %{"post" => %{"text" => text, "retry" => retry} = params},
        %{assigns: %{room: %{id: room_id} = room, thread_id: thread_id, operator: operator}} =
          socket
      )
      when is_binary(text) do
    mentions = selected_mentions(room, params["mention"], text, operator)
    socket = assign(socket, post_form: to_form(params, as: :post))

    with {:ok, files} <- attachment_files(socket),
         attrs = %{text: text, thread_id: thread_id, mentions: mentions, attachments: files},
         {:ok, message_id} <- send_message(socket, room, attrs, retry) do
      {:noreply,
       socket
       |> Dictation.cancel()
       |> cancel_attachments()
       |> show_post(room_id, message_id, mentions)}
    else
      {:error, reason} when reason in [:room_not_found, %{"code" => "room_not_found"}] ->
        {:noreply, missing_room(socket)}

      {:error, :upload_incomplete} ->
        {:noreply, socket}

      {:error, :attachment_storage_error} ->
        {:noreply,
         put_flash(socket, :error, "The files could not be saved. Try sending them again.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "The message could not be sent.")}
    end
  end

  def handle_event("add-agent", %{"member" => %{"agent" => id}}, socket) do
    with %{kind: :group, id: room_id} <- socket.assigns.room,
         {:ok, _result} <-
           chat_request(socket, "chat.rooms.add_agent", room_id, {:add_agent, room_id, id}),
         {:ok, room} <- get_room(socket, room_id) do
      {:noreply,
       socket
       |> assign(room: room, member_form: to_form(%{"agent" => ""}, as: :member))
       |> assign_room_agents(room)}
    else
      _other -> {:noreply, put_flash(socket, :error, "The Agent could not join this room.")}
    end
  end

  def handle_event(
        "respond-to-card",
        %{"message" => message_id, "option" => option},
        %{assigns: %{room: %{id: room}}} = socket
      ) do
    case chat_request(
           socket,
           "chat.card.respond",
           room,
           {:respond_to_card, room, message_id, option}
         ) do
      {:ok, _response} ->
        {:noreply, socket |> reload_messages(room) |> refresh_card(room, message_id)}

      {:error, %{"code" => "interaction_already_answered"}} ->
        {:noreply, refresh_card(socket, room, message_id)}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "This card could not accept your reply.")}
    end
  end

  def handle_event("stop-reply", %{"turn" => turn, "agent" => agent}, socket) do
    %{room: room, thread_id: thread} = socket.assigns

    with %{id: room_id} <- room,
         true <- is_binary(thread) || flat_conversation?(room),
         {:ok, _reply} <-
           chat_request(socket, "chat.cancel", agent, {:cancel, agent, room_id, turn}) do
      {:noreply, load_reply_statuses(socket, room_id, thread)}
    else
      _error -> {:noreply, show_stop_error(socket, room, agent, turn)}
    end
  end

  def handle_event("older", _params, socket) do
    %{room: room, thread_id: thread_id, older: older} = socket.assigns

    with %{id: _room_id} <- room,
         cursor when is_binary(cursor) <- older,
         {:ok, page} <- page(socket, room, thread_id, before: cursor) do
      socket =
        Enum.reduce(Enum.reverse(page.messages), socket, fn item, acc ->
          stream_insert(acc, :messages, item, at: 0)
        end)

      {:noreply, assign(socket, older: page.next)}
    else
      {:error, :room_not_found} -> {:noreply, missing_room(socket)}
      _other -> {:noreply, socket}
    end
  end

  def handle_event("more-rooms", _params, %{assigns: %{room_cursor: cursor}} = socket)
      when is_binary(cursor),
      do: {:noreply, load_rooms(socket, socket.assigns.room_cursor)}

  def handle_event("more-private-chats", _params, %{assigns: %{chats_cursor: cursor}} = socket)
      when is_binary(cursor),
      do: {:noreply, load_private_chats(socket, cursor)}

  def handle_event(
        "show-full-message",
        %{"id" => id},
        %{assigns: %{room: %{id: room_id}}} = socket
      ) do
    case chat_request(socket, "chat.message.get", room_id, {:get_message, room_id, id}) do
      {:ok, message} ->
        {:noreply, assign(socket, full_message: message_from_link(message))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "The message could not be opened.")}
    end
  end

  def handle_event("close-full-message", _params, socket),
    do: {:noreply, assign(socket, full_message: nil)}

  def handle_event("show-lua-calls", %{"id" => id}, socket) do
    room = socket.assigns.room

    if operator_conversation?(room) do
      inspection =
        case socket.assigns.lua_calls do
          %{message_id: ^id} = existing -> existing
          _other -> get_lua_calls(socket, room.id, id)
        end

      {:noreply, assign(socket, lua_calls: inspection, lua_calls_open?: true)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("close-lua-calls", _params, socket),
    do: {:noreply, assign(socket, :lua_calls_open?, false)}

  def handle_event(
        "search-room",
        %{"search" => %{"terms" => terms}},
        %{assigns: %{room: %{id: id}}} = socket
      )
      when is_binary(terms) do
    {:noreply, search_room(socket, id, terms, nil)}
  end

  def handle_event("search-link-operations", %{"catalog" => %{"terms" => terms}}, socket) do
    %{room: room, current_scope: scope, room_subscription: subscription} = socket.assigns

    with %{id: id} <- room,
         {:ok, context} <- BrowserAuth.chat_catalog_context(scope, id),
         context = catalog_event_context(context, subscription),
         {:ok, %{"items" => items}} <- Link.catalog(context, {:search, terms}) do
      {:noreply,
       socket
       |> assign(
         catalog_form: to_form(%{"terms" => terms}, as: :catalog),
         catalog_searched?: true
       )
       |> stream(:link_operations, items, reset: true)}
    else
      _error -> {:noreply, put_flash(socket, :error, "Link operations could not be loaded.")}
    end
  end

  def handle_event("more-search-results", _params, socket) do
    %{room: room, search_form: form, search_cursor: cursor} = socket.assigns

    with %{id: id} <- room, cursor when is_binary(cursor) <- cursor do
      {:noreply, search_room(socket, id, form[:terms].value, cursor)}
    else
      _other -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async({:dictation, id}, result, socket),
    do: {:noreply, Dictation.finish(socket, id, result)}

  @impl true
  def handle_info(
        {:jidoka_link_event, stream, %{type: "jidoka.link.event.chat.changed", data: data}},
        %{assigns: %{room_subscription: {%{event_stream: stream}, subscription_id, room_id}}} =
          socket
      ) do
    if data == %{"room_id" => room_id, "subscription_id" => subscription_id} do
      {:noreply, reload_messages(socket, room_id, true)}
    else
      {:noreply, socket}
    end
  end

  def handle_info(
        {:chat_reply_progress, room, turn, {:lua_call, message_id, call}},
        %{assigns: %{room: %{id: room} = current_room, thread_id: nil}} = socket
      ) do
    if operator_conversation?(current_room) do
      {:noreply, update(socket, :lua_calls, &update_lua_calls(&1, turn, message_id, call))}
    else
      {:noreply, socket}
    end
  end

  def handle_info(
        {:chat_reply_progress, room, turn, event},
        %{assigns: %{room: %{id: room}, thread_id: nil}} = socket
      ) do
    if pending_reply?(socket.assigns.reply_statuses, turn) do
      {:noreply, update(socket, :reply_preview, &update_reply_preview(&1, turn, event))}
    else
      {:noreply, socket}
    end
  end

  def handle_info(:upgrade_status_changed, socket),
    do: {:noreply, assign(socket, :upgrade_notice, Link.system(:upgrade_status).notification)}

  def handle_info(
        {:poll_operator_tests, token},
        %{assigns: %{operator_test_timer: token, room: %{id: room}}} = socket
      ) do
    socket = assign(socket, :operator_test_timer, nil)

    socket =
      Enum.reduce(socket.assigns.operator_tests_running, socket, fn id, acc ->
        case Link.agents({:get_chat_test, user(acc), room, id}) do
          {:ok, run} ->
            track_operator_test(stream_insert(acc, :operator_tests, run, update_only: true), run)

          {:error, _reason} ->
            acc
        end
      end)

    {:noreply, schedule_operator_test_poll(socket)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp update_reply_preview(_preview, turn, {:start, stream}),
    do: %{turn: turn, stream: stream, text: "", visible_text: ""}

  defp update_reply_preview(%{turn: turn, stream: stream} = preview, turn, {:text, stream, text})
       when byte_size(preview.text) < @reply_preview_bytes do
    remaining = @reply_preview_bytes - byte_size(preview.text)
    text = preview.text <> String.byte_slice(text, 0, remaining)
    %{preview | text: text, visible_text: RichText.streaming_text(text)}
  end

  defp update_reply_preview(%{turn: turn, stream: stream}, turn, {:discard, stream}), do: nil
  defp update_reply_preview(preview, _turn, _event), do: preview

  defp get_lua_calls(socket, room, id) do
    case Link.chat({:operator_lua_calls, user(socket), room, id}) do
      {:ok, calls} -> %{message_id: id, calls: calls}
      {:error, _reason} -> %{message_id: id, calls: [], unavailable?: true}
    end
  end

  defp update_lua_calls(%{turn: turn} = inspection, turn, _message_id, call) do
    calls = inspection.calls

    calls =
      case Enum.find_index(calls, &(&1.id == call.id)) do
        nil -> calls ++ [call]
        index -> List.replace_at(calls, index, call)
      end

    %{inspection | calls: calls}
  end

  defp update_lua_calls(_inspection, turn, message_id, call),
    do: %{turn: turn, message_id: message_id, calls: [call]}

  defp catalog_event_context(context, {%{event_stream: stream}, _id, _room}),
    do: Map.put(context, :event_stream, stream)

  defp catalog_event_context(context, nil), do: context

  defp search_room(socket, id, terms, cursor) do
    opts = if cursor, do: %{"limit" => 10, "before" => cursor}, else: %{"limit" => 10}

    case chat_request(socket, "chat.search", id, {:search, id, terms, opts}) do
      {:ok, %{"messages" => hits, "next" => next}} ->
        socket
        |> assign(
          search_form: search_form(terms),
          search_results: cursor != nil || hits != [],
          search_cursor: next
        )
        |> stream(:search_hits, hits, reset: is_nil(cursor))

      {:error, %{"code" => "invalid_input"}} ->
        put_flash(socket, :error, "Enter a short search phrase with at least one word.")

      {:error, _reason} ->
        put_flash(socket, :error, "The search could not be completed.")
    end
  end

  defp message_from_link(message) do
    %{
      id: message["message_id"],
      author: %{
        kind: if(message["author"]["kind"] == "agent", do: :agent, else: :human),
        id: message["author"]["id"]
      },
      text: message["text"],
      reply_count: message["reply_count"],
      truncated?: message["truncated"],
      timestamp: message["timestamp"],
      interaction: message["interaction"],
      attachments: Enum.map(message["attachments"], &attachment_description/1)
    }
  end

  defp attachment_description(file) do
    %{
      id: file["id"],
      filename: file["filename"],
      media_type: file["media_type"],
      size: file["size"],
      image?: file["image?"],
      inline?: file["inline?"]
    }
  end

  defp search_author(%{"kind" => "agent", "id" => id}, _user, names), do: Map.get(names, id, id)
  defp search_author(%{"id" => id}, user, names), do: author(%{kind: :human, id: id}, user, names)

  defp attachment_files(socket) do
    upload = socket.assigns.uploads.attachments

    with {_, []} <- uploaded_entries(socket, :attachments),
         [] <- upload_errors(upload) do
      files =
        Enum.map(upload.entries, fn entry ->
          consume_uploaded_entry(socket, entry, fn %{path: path} ->
            case File.read(path) do
              {:ok, bytes} -> {:postpone, %{filename: entry.client_name, bytes: bytes}}
              {:error, _reason} -> {:postpone, :read_error}
            end
          end)
        end)

      if :read_error in files, do: {:error, :attachment_storage_error}, else: {:ok, files}
    else
      _incomplete -> {:error, :upload_incomplete}
    end
  end

  defp cancel_attachments(socket) do
    socket.assigns.uploads.attachments.entries
    |> Enum.reject(& &1.cancelled?)
    |> Enum.reduce(socket, fn entry, acc -> cancel_upload(acc, :attachments, entry.ref) end)
  end

  defp change_room(socket, nil, _thread) do
    {:ok,
     socket
     |> unsubscribe()
     |> Dictation.cancel()
     |> cancel_attachments()
     |> assign(room: nil, drafts: [], reply_preview: nil, lua_calls: nil, page_title: "Chat")}
  end

  defp change_room(socket, room_id, thread_id) do
    with {:ok, room} <- get_room(socket, room_id),
         thread_id = if(operator_conversation?(room), do: nil, else: thread_id),
         {:ok, page} <- page(socket, room, thread_id, []),
         {:ok, socket} <- subscribe(socket, room) do
      {preview, lua_calls} =
        if match?(%{room: %{id: ^room_id}, thread_id: ^thread_id}, socket.assigns),
          do: {socket.assigns.reply_preview, socket.assigns.lua_calls},
          else: {nil, nil}

      {:ok,
       socket
       |> Dictation.cancel()
       |> cancel_attachments()
       |> assign(
         room: room,
         chat_start_key: Jido.Id.uuid7(),
         sidebar_open?: false,
         operator_panel: :auto,
         operator_test_form: nil,
         catalog_form: to_form(%{"terms" => ""}, as: :catalog),
         catalog_searched?: false,
         thread_id: thread_id,
         reply_preview: preview,
         lua_calls: lua_calls,
         lua_calls_open?: false,
         full_message: nil,
         search_form: search_form(),
         search_results: nil,
         search_cursor: nil,
         page_title: room_title(room, socket.assigns.agent_names),
         post_form: post_form()
       )
       |> load_drafts(room)
       |> load_operator_tests(room, nil)
       |> assign_room_agents(room)
       |> load_private_chats(nil)
       |> stream(:link_operations, [], reset: true)
       |> show_page(page)
       |> load_reply_statuses(room_id, thread_id)
       |> catch_up(room_id)}
    end
  end

  defp send_message(
         socket,
         %{id: room, prompt_agent_id: agent},
         %{thread_id: nil, attachments: [], text: text},
         retry
       )
       when is_binary(agent) do
    with {:ok, %{"message_id" => id}} <-
           chat_request(socket, "chat.prompt", agent, {:prompt, agent, room, text, retry}),
         do: {:ok, id}
  end

  defp send_message(socket, room, %{attachments: [], text: text} = attrs, retry) do
    opts = %{"mention_agent_ids" => Enum.map(attrs.mentions, fn {:agent, id} -> id end)}
    opts = if attrs.thread_id, do: Map.put(opts, "thread_id", attrs.thread_id), else: opts

    with {:ok, %{"message_id" => id}} <-
           chat_request(socket, "chat.post", room.id, {:post, room.id, text, retry, opts}),
         do: {:ok, id}
  end

  defp send_message(socket, room, attrs, retry) do
    with {:ok, message} <- Link.chat({:post, user(socket), room.id, attrs, retry}),
         do: {:ok, message.id}
  end

  defp show_post(socket, room_id, id, mentions) do
    if is_nil(socket.assigns.thread_id) && open_reply_thread?(socket.assigns.room, mentions) do
      push_patch(socket, to: conversation_path(socket.assigns, room_id, %{thread: id}))
    else
      socket
      |> assign(post_form: post_form(), lua_calls: nil, lua_calls_open?: false)
      |> reload_messages(room_id)
    end
  end

  defp open_reply_thread?(room, mentions) do
    not flat_conversation?(room) and
      (match?(%{kind: :dm, agents: [_], participants: [_, _]}, room) or
         (room.kind == :group and mentions != []))
  end

  defp new_private_path(%{live_action: :operator} = assigns, room),
    do: JidokaWeb.path(assigns, ~p"/agents/operator?#{%{room: room}}")

  defp new_private_path(assigns, room), do: JidokaWeb.path(assigns, ~p"/chat/#{room}")

  defp conversation_path(assigns, room, query \\ %{})

  defp conversation_path(
         %{live_action: :operator, operator_room_param: selected} = assigns,
         _room,
         query
       ) do
    query = if selected, do: Map.put(query, :room, selected), else: query
    JidokaWeb.path(assigns, ~p"/agents/operator?#{query}")
  end

  defp conversation_path(assigns, room, query),
    do: JidokaWeb.path(assigns, ~p"/chat/#{room}?#{query}")

  defp open_agent_dm(%{assigns: %{operator: %{id: id}}} = socket, id),
    do:
      socket
      |> assign(sidebar_form: nil)
      |> push_patch(to: JidokaWeb.path(socket, ~p"/agents/operator"))

  defp open_agent_dm(socket, id) do
    with {:ok, %{"room_id" => room_id}} <-
           chat_request(socket, "chat.rooms.open_dm", id, {:open_dm, id}) do
      socket
      |> assign(sidebar_form: nil)
      |> push_patch(to: JidokaWeb.path(socket, ~p"/chat/#{room_id}"))
    else
      {:error, _reason} -> put_flash(socket, :error, "The direct message could not be opened.")
    end
  end

  defp toggle_form(socket, form) do
    assign(socket, :sidebar_form, if(socket.assigns.sidebar_form == form, do: nil, else: form))
  end

  defp agent_names do
    case Link.agents(:list) do
      {:ok, entries} -> Map.new(entries, &{&1.id, &1.document["name"]})
      {:error, _reason} -> %{}
    end
  end

  defp saved_operator(user, names) do
    with {:ok, %{agent_id: id}} <- Link.onboarding({:status, user}),
         {:ok, name} <- Map.fetch(names, id) do
      %{id: id, name: name}
    else
      _other -> nil
    end
  end

  defp refresh_agents(socket),
    do: socket |> assign(:agent_names, agent_names()) |> stream_agents()

  defp stream_agents(socket) do
    operator = socket.assigns.operator
    query = socket.assigns.agent_filter[:query].value |> String.trim() |> String.downcase()

    rows =
      socket.assigns.agent_names
      |> Map.delete(operator && operator.id)
      |> agent_options()
      |> Enum.filter(fn {name, id} ->
        String.contains?(String.downcase(name), query) or
          String.contains?(String.downcase(id), query)
      end)
      |> Enum.map(fn {name, id} -> agent_row(id, name, socket.assigns.room) end)

    socket
    |> assign(:agent_matches?, rows != [] || query == "")
    |> stream(:agents, rows, reset: true)
  end

  defp maybe_prepare_operator_starter(%{assigns: %{operator_starter?: true}} = socket) do
    socket = assign(socket, :operator_starter?, false)

    if operator_conversation?(socket.assigns.room),
      do: prepare_operator_starter(socket, "create"),
      else: socket
  end

  defp maybe_prepare_operator_starter(socket), do: socket

  defp prepare_operator_starter(socket, starter) do
    case OperatorWork.starter_text(starter) do
      nil ->
        socket

      text ->
        editor = "chat-editor-#{socket.assigns.post_form[:retry].value}"
        push_event(socket, "chat:starter", %{editor: editor, text: text})
    end
  end

  defp agent_row(id, name, room) do
    %{id: id, name: name, active?: match?(%{private_chat: %{agent_id: ^id}}, room)}
  end

  defp refresh_card(socket, room_id, message_id) do
    with {:ok, %{"interaction" => card} = result} <-
           chat_request(socket, "chat.message.get", room_id, {:get_message, room_id, message_id}) do
      socket
      |> update(:root, &update_card(&1, message_id, card))
      |> update(:full_message, &update_card(&1, message_id, card))
      |> stream_insert(:messages, message_from_link(result), update_only: true)
    else
      _unavailable -> socket
    end
  end

  defp update_card(%{id: id} = message, id, card), do: %{message | interaction: card}
  defp update_card(message, _id, _card), do: message

  defp reload_messages(socket, room_id, notify? \\ false) do
    with {:ok, room} <- get_room(socket, room_id),
         {:ok, page} <- page(socket, room, socket.assigns.thread_id, []) do
      socket =
        socket
        |> assign(room: room, root: Map.get(page, :root))
        |> load_drafts(room)
        |> stream(:messages, page.messages)
        |> load_reply_statuses(room_id, socket.assigns.thread_id)

      if notify? do
        last_message = List.last(page.messages)

        push_event(socket, "chat:updated", %{
          room_id: room_id,
          last_message_id: last_message && last_message.id
        })
      else
        socket
      end
    else
      {:error, _reason} -> missing_room(socket)
    end
  end

  defp load_reply_statuses(socket, room_id, nil) do
    room = socket.assigns.room

    cond do
      operator_conversation?(room) ->
        Link.chat({:operator_reply_status, user(socket), room_id})
        |> assign_reply_statuses(socket)

      flat_conversation?(room) ->
        Link.chat({:private_reply_status, user(socket), room_id}) |> assign_reply_statuses(socket)

      true ->
        assign(socket, reply_statuses: [], reply_preview: nil)
    end
  end

  defp load_reply_statuses(socket, room_id, root_id) do
    request = {:thread_reply_status, room_id, root_id}

    socket
    |> chat_request("chat.thread.reply_status", room_id, request)
    |> assign_reply_statuses(socket)
  end

  defp assign_reply_statuses({:ok, %{"replies" => statuses}}, socket) do
    preview = socket.assigns.reply_preview
    preview = if preview && pending_reply?(statuses, preview.turn), do: preview

    lua_calls =
      case socket.assigns.lua_calls do
        %{turn: turn, calls: calls} = inspection ->
          if pending_reply?(socket.assigns.reply_statuses, turn) and
               not pending_reply?(statuses, turn) do
            %{inspection | calls: Enum.map(calls, &finish_lua_preview/1)}
          else
            inspection
          end

        inspection ->
          inspection
      end

    assign(socket, reply_statuses: statuses, reply_preview: preview, lua_calls: lua_calls)
  end

  defp assign_reply_statuses({:error, _reason}, socket),
    do: assign(socket, reply_statuses: [], reply_preview: nil)

  defp finish_lua_preview(%{status: :running} = call), do: %{call | status: :interrupted}
  defp finish_lua_preview(call), do: call

  defp pending_reply?(statuses, turn),
    do: Enum.any?(statuses, &match?(%{"turn_id" => ^turn, "status" => "pending"}, &1))

  defp show_stop_error(socket, %{id: room}, agent, turn) do
    case chat_request(socket, "chat.turn", agent, {:turn, agent, room, turn}) do
      {:ok, %{"status" => "completed"}} ->
        put_flash(socket, :info, "The reply has already arrived.")

      _other ->
        put_flash(socket, :error, "This reply could not be stopped.")
    end
  end

  defp show_stop_error(socket, _room, _agent, _turn),
    do: put_flash(socket, :error, "This reply could not be stopped.")

  defp reply_status_label("pending"), do: "is working"
  defp reply_status_label("failed"), do: "could not reply"
  defp reply_status_label("cancelled"), do: "reply stopped"

  defp assign_room_agents(socket, room) do
    if can_add_agents?(room, user(socket)) do
      members = MapSet.new(room.agents, & &1.agent_id)

      candidates = agent_options(Map.drop(socket.assigns.agent_names, MapSet.to_list(members)))

      assign(socket, available_agents: candidates)
    else
      assign(socket, available_agents: [])
    end
  end

  defp can_add_agents?(%{kind: :group, owner: {:human, id}, status: :open}, %{id: id}), do: true
  defp can_add_agents?(_room, _user), do: false

  defp operator_member?(%{kind: :group, agents: agents}, %{id: id}),
    do: Enum.any?(agents, &(&1.agent_id == id))

  defp operator_member?(_room, _operator), do: false

  defp selected_mentions(room, selected, text, operator) do
    typed =
      if operator_member?(room, operator) && Regex.match?(@operator_mention, text),
        do: operator.id

    for %{agent_id: id} <- room.agents, id in [typed, selected], do: {:agent, id}
  end

  defp show_page(socket, page) do
    socket
    |> assign(root: Map.get(page, :root), older: page.next)
    |> stream(:messages, page.messages, reset: true)
  end

  defp page(socket, %{id: id} = room, thread, opts) do
    query = history_options(room, thread)
    query = Map.merge(query, Map.new(opts, fn {key, value} -> {Atom.to_string(key), value} end))

    case chat_request(socket, "chat.history", id, {:history, id, query}) do
      {:ok, result} ->
        page = %{
          messages: Enum.map(result["messages"], &message_from_link/1),
          root: result["root"] && message_from_link(result["root"]),
          next: result["next"]
        }

        {:ok, page}

      {:error, %{"code" => "room_not_found"}} ->
        {:error, :room_not_found}

      error ->
        error
    end
  end

  defp history_options(_room, thread) when is_binary(thread), do: %{"thread_id" => thread}
  defp history_options(room, nil), do: %{"timeline" => not flat_conversation?(room)}

  defp operator_conversation?(%{
         kind: :dm,
         owner: {:human, _},
         agents: [%{agent_id: "operator"}]
       }),
       do: true

  defp operator_conversation?(_room), do: false

  defp flat_conversation?(%{private_chat: %{}}), do: true
  defp flat_conversation?(room), do: operator_conversation?(room)

  defp operator_lua_message?(room, %{author: %{kind: :human, id: id}}, %{id: id}),
    do: operator_conversation?(room)

  defp operator_lua_message?(_room, _message, _user), do: false

  defp load_rooms(socket, cursor) do
    opts = if cursor, do: %{"after" => cursor}, else: %{}

    case chat_request(socket, "chat.rooms.list", :self, {:list, opts}) do
      {:ok, %{"rooms" => rooms, "next" => next}} ->
        visible_rooms =
          rooms
          |> Enum.map(&room_from_link/1)
          |> Enum.reject(&listed_agent_dm?(&1, socket.assigns.agent_names))
          |> Enum.map(&mark_active(&1, socket.assigns.room))

        socket
        |> assign(room_cursor: next)
        |> stream(:rooms, visible_rooms)

      {:error, _reason} ->
        put_flash(socket, :error, "The Chat rooms could not be loaded.")
    end
  end

  defp load_private_chats(
         %{assigns: %{room: %{private_chat: %{agent_id: agent}}}} = socket,
         cursor
       ) do
    opts = if cursor, do: %{"agent_id" => agent, "after" => cursor}, else: %{"agent_id" => agent}

    case chat_request(socket, "chat.rooms.list", :self, {:list, opts}) do
      {:ok, %{"rooms" => rooms, "next" => next}} ->
        chats =
          for %{"private_chat" => %{"kind" => "separate"}} = room <- rooms,
              do: room_from_link(room)

        socket
        |> assign(chats_cursor: next, chats_error?: false)
        |> stream(:private_chats, chats, reset: is_nil(cursor))

      {:error, _reason} ->
        socket
        |> assign(chats_cursor: cursor, chats_error?: true)
        |> stream(:private_chats, [], reset: is_nil(cursor))
    end
  end

  defp load_private_chats(socket, _cursor),
    do:
      socket
      |> assign(chats_cursor: nil, chats_error?: false)
      |> stream(:private_chats, [], reset: true)

  defp get_room(socket, id) do
    with {:ok, room} <- chat_request(socket, "chat.rooms.get", id, {:get, id}),
         do: {:ok, room_from_link(room)}
  end

  defp room_from_link(room) do
    %{
      id: room["room_id"],
      title: room["title"],
      kind: room_kind(room["kind"]),
      status: if(room["status"] == "open", do: :open, else: :closed),
      owner: principal_from_link(room["owner"]),
      inserted_at: room["inserted_at"],
      preview: room["preview"],
      private_chat: private_chat_from_link(room["private_chat"]),
      prompt_agent_id: room["prompt_agent_id"],
      agents: Enum.map(room["agent_ids"], &%{agent_id: &1}),
      participants:
        Enum.map(Map.get(room, "participants", []), &%{principal: principal_from_link(&1)})
    }
  end

  defp private_chat_from_link(%{"agent_id" => id, "kind" => kind}),
    do: %{agent_id: id, kind: if(kind == "main", do: :main, else: :separate)}

  defp private_chat_from_link(nil), do: nil

  defp room_kind("dm"), do: :dm
  defp room_kind("group"), do: :group
  defp room_kind("legacy"), do: :legacy

  defp principal_from_link(%{"kind" => "agent", "id" => id}), do: {:agent, id}
  defp principal_from_link(%{"kind" => "human", "id" => id}), do: {:human, id}

  defp select_sidebar_room(socket, previous) do
    socket
    |> stream_agents()
    |> update_room_row(previous, update_only: true)
    |> update_room_row(socket.assigns.room, at: 0)
  end

  defp update_room_row(socket, nil, _opts), do: socket

  defp update_room_row(socket, room, opts) do
    if listed_agent_dm?(room, socket.assigns.agent_names) do
      socket
    else
      stream_insert(socket, :rooms, mark_active(room, socket.assigns.room), opts)
    end
  end

  defp listed_agent_dm?(%{private_chat: %{agent_id: id}}, names), do: Map.has_key?(names, id)
  defp listed_agent_dm?(_room, _names), do: false

  defp operator_dm?(%{private_chat: %{agent_id: id}}, %{id: id}), do: true
  defp operator_dm?(_room, _operator), do: false

  defp mark_active(room, active),
    do: Map.put(room, :active?, match?(%{id: id} when id == room.id, active))

  defp unsubscribe(%{assigns: %{room_subscription: {events, subscription_id, room}}} = socket) do
    _result = Link.subscriptions(events, {:unsubscribe, subscription_id})
    _result = Link.close_events(events)
    _result = Link.chat({:unsubscribe_reply_progress, user(socket), room})
    assign(socket, :room_subscription, nil)
  end

  defp unsubscribe(socket), do: socket

  defp subscribe(%{assigns: %{room_subscription: {_events, _id, room}}} = socket, %{id: room}),
    do: {:ok, socket}

  defp subscribe(socket, room) do
    if connected?(socket), do: open_room_subscription(socket, room), else: {:ok, socket}
  end

  defp open_room_subscription(socket, %{id: room_id} = room) do
    scope = socket.assigns.current_scope

    with {:ok, context} <- BrowserAuth.chat_context(scope, "subscriptions.subscribe", room_id),
         {:ok, events} <- Link.open_events(context) do
      case Link.subscriptions(events, {:subscribe_room, "chat.changed", room_id}) do
        {:ok, %{"subscription_id" => id}} ->
          socket = unsubscribe(socket)
          subscribe_reply_progress(socket, room)
          {:ok, assign(socket, :room_subscription, {events, id, room_id})}

        {:error, _reason} = error ->
          _result = Link.close_events(events)
          error
      end
    end
  end

  defp subscribe_reply_progress(socket, %{id: id, kind: :dm, agents: [%{agent_id: "operator"}]}),
    do: Link.chat({:subscribe_reply_progress, user(socket), id})

  defp subscribe_reply_progress(_socket, _room), do: :ok

  defp catch_up(socket, room) do
    if connected?(socket), do: reload_messages(socket, room), else: socket
  end

  defp missing_room(socket) do
    socket
    |> unsubscribe()
    |> Dictation.cancel()
    |> cancel_attachments()
    |> assign(room: nil, drafts: [], reply_preview: nil, lua_calls: nil, page_title: "Chat")
    |> select_sidebar_room(socket.assigns.room)
    |> put_flash(:error, "This conversation is unavailable.")
    |> push_patch(to: JidokaWeb.path(socket, ~p"/chat"))
  end

  defp chat_request(socket, operation, target, request) do
    with {:ok, context} <-
           BrowserAuth.chat_context(socket.assigns.current_scope, operation, target),
         do: Link.chat(context, request)
  end

  defp user(socket), do: socket.assigns.current_scope.user

  defp load_drafts(socket, %{kind: :dm, agents: [%{agent_id: "operator"}], id: room}) do
    case Link.agents({:list_drafts, user(socket), room}) do
      {:ok, drafts} ->
        revisions =
          drafts
          |> Enum.filter(&(&1.approved || &1.proposal))
          |> Enum.map(& &1.document["id"])
          |> Enum.uniq()
          |> Map.new(fn id ->
            case Link.agents({:editor, user(socket), id}) do
              {:ok, revision} -> {id, revision}
              {:error, _reason} -> {id, nil}
            end
          end)

        assign(socket, drafts: drafts, draft_revisions: revisions)

      {:error, _reason} ->
        assign(socket, drafts: [], draft_revisions: %{})
    end
  end

  defp load_drafts(socket, _room), do: assign(socket, drafts: [], draft_revisions: %{})

  defp draft_result(socket, {:ok, _draft}, message) do
    socket |> load_drafts(socket.assigns.room) |> put_flash(:info, message)
  end

  defp draft_result(socket, result, _message) do
    message =
      case result do
        {:error, :agent_already_exists} ->
          "An Agent uses this ID. Change the ID and save the draft."

        {:error, :draft_conflict} ->
          "The draft changed. Review the current draft."

        {:error, {:agent_stream_conflict, version}} ->
          "The Agent changed to revision #{version}. Review the proposal against the latest revision."

        {:error, :no_revision_changes} ->
          "The latest revision already has these changes."

        {:error, %{issues: [issue | _]}} ->
          issue.message

        _other ->
          "Jidoka could not save the draft. Check the draft fields and try again."
      end

    socket |> load_drafts(socket.assigns.room) |> put_flash(:error, message)
  end

  defp load_operator_tests(socket, room, cursor) do
    reset? = is_nil(cursor)

    socket =
      if reset? do
        socket
        |> assign(
          operator_test_timer: nil,
          operator_tests_running: MapSet.new(),
          operator_known_runs: MapSet.new(),
          operator_test_cursor: nil
        )
        |> stream(:operator_tests, [], reset: true)
      else
        socket
      end

    if operator_conversation?(room) do
      case Link.agents({:list_chat_tests, user(socket), room.id, cursor}) do
        {:ok, %{tests: tests, next: next}} ->
          socket
          |> assign(operator_test_cursor: next, operator_tests_error?: false)
          |> assign(:operator_tests_empty?, reset? && tests == [])
          |> stream(:operator_tests, tests)
          |> then(&Enum.reduce(tests, &1, fn run, acc -> track_operator_test(acc, run) end))
          |> schedule_operator_test_poll()

        {:error, _reason} ->
          assign(socket, :operator_tests_error?, true)
      end
    else
      assign(socket, operator_tests_empty?: true, operator_tests_error?: false)
    end
  end

  defp show_operator_test(socket, run) do
    socket
    |> assign(operator_tests_empty?: false, operator_panel: :open)
    |> stream_insert(:operator_tests, run, at: 0)
    |> track_operator_test(run)
    |> schedule_operator_test_poll()
    |> push_event("chat:test-focus", %{id: "operator-test-#{run.id}"})
  end

  defp track_operator_test(socket, %{id: id, status: status}) do
    socket
    |> update(:operator_known_runs, &MapSet.put(&1, id))
    |> update(:operator_tests_running, fn running ->
      if status == :running, do: MapSet.put(running, id), else: MapSet.delete(running, id)
    end)
  end

  defp schedule_operator_test_poll(socket) do
    if connected?(socket) && is_nil(socket.assigns.operator_test_timer) &&
         MapSet.size(socket.assigns.operator_tests_running) > 0 do
      token = make_ref()
      Process.send_after(self(), {:poll_operator_tests, token}, 300)
      assign(socket, :operator_test_timer, token)
    else
      socket
    end
  end

  defp operator_test_error(socket, reason) do
    message =
      case reason do
        :invalid_test_input ->
          "Enter test input of up to 16,000 bytes."

        :invalid_test_expectation ->
          "Enter expected text of up to 1,000 bytes."

        :unsupported_test_agent ->
          "Select a basic Chat Agent with a model and instructions."

        {:agent_stream_conflict, version} ->
          "The Agent changed to revision #{version}. Open a new test for the latest revision."

        _reason ->
          "This Agent test is unavailable."
      end

    put_flash(socket, :error, message)
  end

  defp post_form,
    do: to_form(%{"text" => "", "mention" => "", "retry" => Jido.Id.uuid7()}, as: :post)

  defp agent_options(names) do
    names
    |> Enum.map(fn {id, name} -> {name, id} end)
    |> Enum.sort_by(fn {name, id} -> {String.downcase(name), id} end)
  end

  defp room_title(%{prompt_agent_id: id, title: "Direct message"}, names) when is_binary(id),
    do: Map.get(names, id, id) <> " · Private chat"

  defp room_title(%{kind: :dm, title: "Direct message", agents: [%{agent_id: id}]}, names),
    do: Map.get(names, id, id)

  defp room_title(room, _names), do: room.title

  defp private_chat_label(%{title: title}) when title != "Direct message", do: title

  defp private_chat_label(%{inserted_at: %DateTime{} = time}),
    do: Calendar.strftime(time, "%b %-d, %Y at %H:%M:%S UTC")

  defp private_chat_label(%{inserted_at: time} = chat) when is_binary(time) do
    case DateTime.from_iso8601(time) do
      {:ok, date, _offset} -> private_chat_label(%{chat | inserted_at: date})
      _invalid -> "Private chat"
    end
  end

  defp private_chat_label(_chat), do: "Private chat"

  defp compose_label(%{kind: :dm, agents: [%{agent_id: id}]}, names, _thread),
    do: "Message " <> Map.get(names, id, id)

  defp compose_label(_room, _names, nil), do: "Message"
  defp compose_label(_room, _names, _thread), do: "Reply in thread"

  defp author(%{kind: :agent, id: id}, _user, names), do: Map.get(names, id, id)
  defp author(%{kind: :human, id: id}, %{id: id, name: name}, _names), do: name || "You"
  defp author(_author, _user, _names), do: "Member"

  defp room_members(%{participants: participants}, user, names) do
    for %{principal: {kind, id}} <- participants do
      %{kind: kind, name: author(%{kind: kind, id: id}, user, names)}
    end
  end

  defp room_members(_room, _user, _names), do: []

  defp mention_options(%{kind: :group, agents: agents}, names),
    do: Enum.map(agents, &{Map.get(names, &1.agent_id, &1.agent_id), &1.agent_id})

  defp mention_options(_room, _names), do: []

  defp search_form(terms \\ ""), do: to_form(%{"terms" => terms}, as: :search)
end

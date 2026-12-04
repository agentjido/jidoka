defmodule JidokaWeb.ChatUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaLink, as: Link
  alias JidokaWeb.ChatLive
  alias Phoenix.LiveView.{Lifecycle, Socket, Utils}

  @moduletag :unit
  @owner %{id: "owner", name: "Owner"}
  @scope %{user: @owner}
  @room "operations"
  @agent "scout"

  test "opens and filters a group room, looks up pages, and opens the full message" do
    socket = open(:group, [message("initial", "Welcome")])
    document = render(socket)
    assert text(document, "#messages-initial") =~ "Welcome"
    assert exists?(document, "#chat-thread-initial[href='/tools/chat/operations?thread=initial']")
    assert text(document, "#chat-room-members") =~ "Owner"
    assert exists?(document, "#chat-agents #chat-agent-scout")

    socket = event(socket, "find-chat-agents", %{"agents" => %{"query" => " SCOUT "}})
    assert exists?(render(socket), "#chat-agent-scout")

    missing = event(socket, "find-chat-agents", %{"agents" => %{"query" => "missing"}})
    assert exists?(render(missing), "#chat-agent-no-matches")

    expect(Link, :chat, fn %{operation: "chat.search"},
                           {:search, @room, "review", %{"limit" => 10}} ->
      {:ok, %{"messages" => [message("hit", "First review")], "next" => "next-page"}}
    end)

    socket = event(socket, "search-room", %{"search" => %{"terms" => "review"}})
    assert text(render(socket), "#search-hit") =~ "First review"
    assert exists?(render(socket), "#chat-more-search-results")

    expect(Link, :chat, fn
      %{operation: "chat.search"},
      {:search, @room, "review", %{"before" => "next-page", "limit" => 10}} ->
        {:ok, %{"messages" => [message("second", "Second review")], "next" => nil}}
    end)

    socket = event(socket, "more-search-results", %{})
    assert text(render(socket), "#search-second") =~ "Second review"
    refute exists?(render(socket), "#chat-more-search-results")

    expect(Link, :chat, fn %{operation: "chat.message.get"}, {:get_message, @room, "hit"} ->
      {:ok, message("hit", "**Full** review")}
    end)

    socket = event(socket, "show-full-message", %{"id" => "hit"})
    assert text(render(socket), "#chat-full-message-content .chat-markdown strong") == "Full"
    refute exists?(render(event(socket, "close-full-message", %{})), "#chat-full-message")
  end

  test "shows useful Chat errors, keeps the failed post, and redirects a missing room" do
    socket = open(:group)

    expect(Link, :chat, fn %{operation: "chat.search"}, {:search, @room, "!!!", _opts} ->
      {:error, %{"code" => "invalid_input"}}
    end)

    failed = event(socket, "search-room", %{"search" => %{"terms" => "!!!"}})
    assert flash(failed) =~ "Enter a short search phrase"

    expect(Link, :chat, fn %{operation: "chat.message.get"}, {:get_message, @room, "missing"} ->
      {:error, :not_found}
    end)

    assert flash(event(socket, "show-full-message", %{"id" => "missing"})) =~
             "could not be opened"

    expect(Link, :chat, fn
      %{operation: "chat.post"},
      {:post, @room, "Ask @scout, skip @other", "retry", %{"mention_agent_ids" => [@agent]}} ->
        {:error, :busy}
    end)

    post = %{"text" => "Ask @scout, skip @other", "retry" => "retry"}
    failed = event(socket, "post", %{"post" => post})
    assert flash(failed) =~ "The message could not be sent."
    assert text(render(failed), "#chat-editor-retry-text") == post["text"]

    expect(Link, :chat, fn %{operation: "chat.rooms.get"}, {:get, "gone"} ->
      {:error, :room_not_found}
    end)

    assert {:noreply, missing} = ChatLive.handle_params(%{"room" => "gone"}, "/", socket)
    assert {:live, :patch, %{to: "/tools/chat"}} = missing.redirected
    assert flash(missing) =~ "This conversation is unavailable."
  end

  test "creates a room and opens an agent conversation through Link" do
    socket = open(:group)

    assert event(socket, "toggle-sidebar", %{}).assigns.sidebar_open? !=
             socket.assigns.sidebar_open?

    assert event(socket, "show-room-form", %{}).assigns.sidebar_form == :room

    expect(Link, :chat, fn %{operation: "chat.rooms.create"}, {:create_room, ""} ->
      {:error, :invalid_title}
    end)

    assert flash(event(socket, "create-room", %{"group" => %{"title" => ""}})) =~
             "Enter a valid room name."

    expect(Link, :chat, fn %{operation: "chat.rooms.create"}, {:create_room, "Handoff"} ->
      {:ok, %{"room_id" => "handoff"}}
    end)

    created = event(socket, "create-room", %{"group" => %{"title" => "Handoff"}})
    assert {:live, :patch, %{to: "/tools/chat/handoff"}} = created.redirected

    expect(Link, :chat, fn %{operation: "chat.rooms.open_dm"}, {:open_dm, @agent} ->
      {:ok, %{"room_id" => "direct"}}
    end)

    opened = event(socket, "open-agent-chat", %{"agent" => @agent})
    assert {:live, :patch, %{to: "/tools/chat/direct"}} = opened.redirected
  end

  test "refreshes room members on add and retains the room when Link rejects the change" do
    socket = open(:group)
    params = %{"member" => %{"agent" => "operator"}}

    expect(Link, :chat, fn
      %{operation: "chat.rooms.add_agent"}, {:add_agent, @room, "operator"} ->
        {:error, :forbidden}
    end)

    assert flash(event(socket, "add-agent", params)) =~ "The Agent could not join this room."

    expect(Link, :chat, 2, fn
      %{operation: "chat.rooms.add_agent"}, {:add_agent, @room, "operator"} ->
        {:ok, %{}}

      %{operation: "chat.rooms.get"}, {:get, @room} ->
        {:ok, Map.put(room(:group), "agent_ids", [@agent, "operator"])}
    end)

    updated = event(socket, "add-agent", params)
    assert updated.assigns.room.agents == [%{agent_id: @agent}, %{agent_id: "operator"}]
    assert updated.assigns.member_form[:agent].value == ""
  end

  test "appends a room page and prepends older messages using their respective cursors" do
    socket = open(:group, [message("recent", "Recent")])
    socket = assign(socket, room_cursor: "rooms-next", older: "messages-next")

    expect(Link, :chat, 2, fn
      %{operation: "chat.rooms.list"}, {:list, %{"after" => "rooms-next"}} ->
        {:ok, %{"rooms" => [Map.put(room(:group), "room_id", "next-room")], "next" => nil}}

      %{operation: "chat.history"},
      {:history, @room, %{"before" => "messages-next", "timeline" => true}} ->
        {:ok, %{"messages" => [message("earlier", "Earlier")], "next" => "end"}}
    end)

    updated = socket |> event("more-rooms", %{}) |> event("older", %{})
    assert updated.assigns.room_cursor == nil
    assert updated.assigns.older == "end"

    assert Enum.map(updated.assigns.streams.messages.inserts, &elem(&1, 0)) == [
             "messages-earlier",
             "messages-recent"
           ]
  end

  test "starts an Operator test, preserves invalid entries, and opens the saved result" do
    socket = open(:operator)
    expect(Link, :agents, fn {:test_profile, @owner, @agent} -> {:ok, %{revision: 3}} end)
    socket = event(socket, "open-operator-test", %{"agent" => @agent})
    assert text(render(socket), "#operator-test-form h3") == "Test Scout"

    fields = %{"input" => "Review the notes", "expectation" => "Ready"}

    expect(Link, :agents, fn
      {:start_chat_test, @owner, @room, @agent,
       %{id: id, revision: 3, input: "Review the notes", expectation: "Ready"}} ->
        assert is_binary(id)
        {:error, :invalid_test_expectation}
    end)

    failed = event(socket, "start-operator-test", %{"test" => fields})
    assert flash(failed) =~ "Enter expected text"
    assert text(render(failed), "#operator-test-input") == "Review the notes"
    assert exists?(render(failed), "#operator-test-form input[value=Ready]")

    expect(Link, :agents, fn
      {:start_chat_test, @owner, @room, @agent,
       %{revision: 3, input: "Review the notes", expectation: "Ready"}} ->
        {:ok, run("running", :running)}
    end)

    started = event(socket, "start-operator-test", %{"test" => fields})
    assert exists?(render(started), "#operator-test-running[data-status=running]")
    assert [["chat:test-focus", %{id: "operator-test-running"}]] = Utils.get_push_events(started)
    refute exists?(render(started), "#operator-test-form")

    expect(Link, :agents, fn {:get_chat_test, @owner, @room, "previous"} ->
      {:ok, run("previous", :failed)}
    end)

    saved = event(socket, "open-operator-test-result", %{"id" => "previous"})
    assert exists?(render(saved), "#operator-test-previous[data-status=failed]")
    assert [["chat:test-focus", %{id: "operator-test-previous"}]] = Utils.get_push_events(saved)

    expect(Link, :agents, fn {:get_chat_test, @owner, @room, "gone"} -> {:error, :not_found} end)
    assert flash(event(socket, "open-operator-test-result", %{"id" => "gone"})) =~ "unavailable"

    cancelled = event(socket, "cancel-operator-test", %{})
    refute exists?(render(cancelled), "#operator-test-form")
  end

  test "keeps Agent testing in Operator Chat and loads older saved results on demand" do
    group = open(:group)

    assert flash(event(group, "open-operator-test", %{"agent" => @agent})) =~
             "Select a basic Chat Agent"

    assert flash(event(group, "open-operator-test-result", %{"id" => "previous"})) =~
             "unavailable"

    socket = open(:operator, [], %{tests: [run("latest", :succeeded)], next: "older"})

    expect(Link, :agents, fn {:list_chat_tests, @owner, @room, "older"} ->
      {:error, :not_available}
    end)

    failed = event(socket, "more-operator-tests", %{})
    assert text(render(failed), "#operator-work [role=status]") =~ "could not read the tests"

    expect(Link, :agents, fn {:list_chat_tests, @owner, @room, "older"} ->
      {:ok, %{tests: [run("older", :unknown)], next: nil}}
    end)

    document = render(event(failed, "more-operator-tests", %{}))
    assert exists?(document, "#operator-test-older[data-status=unknown]")
    refute exists?(document, "#operator-more-tests")
  end

  test "refreshes stale Operator draft details after an approval conflict" do
    socket = open(:operator)

    expect(Link, :agents, fn {:approve_draft, @owner, @room, "draft", 2} ->
      {:error, {:agent_stream_conflict, 3}}
    end)

    proposal = %{
      id: "draft",
      approved: false,
      version: 3,
      document: %{"id" => @agent, "name" => "Scout"},
      proposal: %{
        "base" => 2,
        "changes" => %{"prompt" => %{"before" => "Read", "after" => "Review"}}
      }
    }

    expect(Link, :agents, fn {:list_drafts, @owner, @room} -> {:ok, [proposal]} end)

    expect(Link, :agents, fn {:editor, @owner, @agent} ->
      {:ok, %{definition_version: 3, stream_version: 3, live_revision: 1}}
    end)

    failed = event(socket, "approve-agent-draft", %{"draft" => "draft", "version" => "2"})
    assert flash(failed) =~ "The Agent changed to revision 3"
    assert exists?(render(failed), "#review-latest-agent-revision-draft[phx-value-version='3']")

    expect(Link, :agents, fn {:rebase_chat_revision, @owner, @room, "draft", 3} ->
      {:error, :no_revision_changes}
    end)

    expect(Link, :agents, fn {:list_drafts, @owner, @room} -> {:ok, []} end)

    updated =
      event(failed, "review-latest-agent-revision", %{"draft" => "draft", "version" => "3"})

    assert flash(updated) =~ "already has these changes"
    refute exists?(render(updated), "#agent-draft-draft")
  end

  test "opens the Operator to start an Agent and sends the starter to the active composer" do
    socket = open(:group)
    started = event(socket, "start-agent", %{})
    assert {:live, :patch, %{to: "/tools/chat/dm/operator"}} = started.redirected

    socket = open(:operator)
    started = event(socket, "start-agent", %{})

    assert [["chat:starter", %{editor: "chat-editor-" <> _, text: text}]] =
             Utils.get_push_events(started)

    assert text == "Help me create a Jido Agent that "

    starter = event(socket, "operator-starter", %{"starter" => "triage"})
    assert [["chat:starter", %{text: text}]] = Utils.get_push_events(starter)
    assert text =~ "sorts incoming requests by urgency"
    assert ^socket = event(socket, "operator-starter", %{"starter" => "removed"})

    opened = event(socket, "show-operator-work", %{"open" => "true"})
    assert exists?(render(opened), "#operator-work-toggle-narrow[aria-expanded=true]")
    closed = event(opened, "show-operator-work", %{"open" => "false"})
    assert exists?(render(closed), "#operator-work-toggle-narrow[aria-expanded=false]")
  end

  test "reruns the failed input against the revision approved in Chat" do
    socket = open(:operator)

    proposal = %{
      id: "draft",
      approved: true,
      approved_revision: 3,
      version: 2,
      document: %{"id" => @agent, "name" => "Scout"},
      proposal: %{"base" => 2, "run_id" => "original", "rerun_id" => "retry"}
    }

    expect(Link, :agents, fn {:list_drafts, @owner, @room} -> {:ok, [proposal]} end)

    expect(Link, :agents, fn {:editor, @owner, @agent} ->
      {:ok, %{definition_version: 3, stream_version: 3, live_revision: 3}}
    end)

    assert {:noreply, socket} = ChatLive.handle_params(%{"room" => @room}, "/", socket)
    missing = event(socket, "rerun-operator-test", %{"draft" => "not-saved"})
    assert flash(missing) == "This Agent test is unavailable."

    saved = run("retry", :running) |> Map.put(:rerun_of, "original")

    expect(Link, :agents, fn
      {:start_chat_test, @owner, @room, @agent, %{id: "retry", revision: 3, rerun_of: "original"}} ->
        {:ok, saved}
    end)

    rerun = event(socket, "rerun-operator-test", %{"draft" => "draft"})
    assert [["chat:test-focus", %{id: "operator-test-retry"}]] = Utils.get_push_events(rerun)
    assert exists?(render(rerun), "#operator-test-retry[data-status=running]")
  end

  test "asks the Operator to fix only a failed test and keeps the original input for its rerun" do
    socket = open(:operator)
    params = %{"run" => "original"}

    expect(Link, :agents, fn {:get_chat_test, @owner, @room, "original"} ->
      {:ok, run("original", :running)}
    end)

    assert flash(event(socket, "ask-operator-for-test-fix", params)) ==
             "This Agent test is unavailable."

    expect(Link, :agents, fn {:get_chat_test, @owner, @room, "original"} ->
      {:ok, run("original", :failed)}
    end)

    expect(Link, :chat, fn
      %{operation: "chat.post", target: @room},
      {:post, @room, text, "fix-test:original", %{"mention_agent_ids" => []}} ->
        assert text =~ "failed test original of Agent scout"
        assert text =~ "Keep the same input for the rerun"
        {:ok, %{"message_id" => "fix-request"}}
    end)

    expect(Link, :chat, 2, fn
      %{operation: "chat.rooms.get", target: @room}, {:get, @room} ->
        {:ok, room(:operator)}

      %{operation: "chat.history", target: @room}, {:history, @room, %{"timeline" => false}} ->
        {:ok, %{"messages" => [message("fix-request", "Fix requested")], "next" => nil}}
    end)

    requested = event(socket, "ask-operator-for-test-fix", params)
    assert text(render(requested), "#messages-fix-request") =~ "Fix requested"
  end

  test "shows only Operator reply progress for the current turn and hides card fences" do
    pending = %{"turn_id" => "turn", "agent_id" => "operator", "status" => "pending"}
    socket = open(:operator, [], %{tests: [], next: nil}, [pending])

    assert {:noreply, socket} =
             ChatLive.handle_info(
               {:chat_reply_progress, @room, "turn", {:start, "stream"}},
               socket
             )

    assert {:noreply, socket} =
             ChatLive.handle_info(
               {:chat_reply_progress, @room, "turn", {:text, "stream", "Ready\n```jido"}},
               socket
             )

    assert {:noreply, socket} =
             ChatLive.handle_info(
               {:chat_reply_progress, @room, "other", {:text, "stream", "Stray"}},
               socket
             )

    document = render(socket)
    assert text(document, "#chat-reply-preview") =~ "Ready"
    refute text(document, "#chat-reply-preview") =~ "```jido"
    refute text(document, "#chat-reply-preview") =~ "Stray"

    call = %{id: "call", status: :running, script: "return 1"}

    assert {:noreply, socket} =
             ChatLive.handle_info(
               {:chat_reply_progress, @room, "turn", {:lua_call, "message", call}},
               socket
             )

    completed = %{call | status: :ok}

    assert {:noreply, socket} =
             ChatLive.handle_info(
               {:chat_reply_progress, @room, "turn", {:lua_call, "message", completed}},
               socket
             )

    document = render(event(socket, "show-lua-calls", %{"id" => "message"}))
    assert text(document, "#chat-lua-message-1 .chat-lua-status") == "Completed"
    refute exists?(document, "#chat-lua-message-2")

    assert {:noreply, socket} =
             ChatLive.handle_info(
               {:chat_reply_progress, @room, "turn", {:discard, "stream"}},
               socket
             )

    refute exists?(render(socket), "#chat-reply-preview")
  end

  test "posts a group mention and opens the reply thread at the stored message address" do
    socket = open(:group)

    expect(Link, :chat, fn
      %{operation: "chat.post", target: @room},
      {:post, @room, "@SCOUT, review @scout.example", "post-key",
       %{"mention_agent_ids" => [@agent]}} ->
        {:ok, %{"message_id" => "posted"}}
    end)

    posted =
      event(socket, "post", %{
        "post" => %{"text" => "@SCOUT, review @scout.example", "retry" => "post-key"}
      })

    assert {:live, :patch, %{to: "/tools/chat/operations?thread=posted"}} = posted.redirected

    expect(Link, :chat, 3, fn
      %{operation: "chat.rooms.get", target: @room}, {:get, @room} ->
        {:ok, room(:group)}

      %{operation: "chat.history", target: @room},
      {:history, @room, %{"thread_id" => "posted"}} ->
        {:ok,
         %{
           "messages" => [message("reply", "Current reply")],
           "root" => message("posted", "Review"),
           "next" => "older"
         }}

      %{operation: "chat.thread.reply_status"}, {:thread_reply_status, @room, "posted"} ->
        {:ok, %{"replies" => []}}
    end)

    assert {:noreply, thread} =
             ChatLive.handle_params(%{"room" => @room, "thread" => "posted"}, "/", %{
               posted
               | redirected: nil
             })

    document = render(thread)
    assert text(document, "#chat-thread-root") =~ "Review"
    assert text(document, "#messages-reply") =~ "Current reply"

    expect(Link, :chat, fn
      %{operation: "chat.history", target: @room},
      {:history, @room, %{"thread_id" => "posted", "before" => "older"}} ->
        {:ok, %{"messages" => [message("older", "Earlier reply")], "next" => nil}}
    end)

    document = render(event(thread, "older", %{}))
    assert text(document, "#messages-older") =~ "Earlier reply"
    assert text(document, "#messages-reply") =~ "Current reply"
  end

  test "stops a direct reply and distinguishes a late reply from a cancellation failure" do
    pending = %{"turn_id" => "turn", "agent_id" => @agent, "status" => "pending", "owned" => true}
    previous = %{"turn_id" => "previous", "agent_id" => @agent, "status" => "failed"}
    socket = open(:direct, [], %{tests: [], next: nil}, [pending, previous])
    params = %{"turn" => "turn", "agent" => @agent}

    assert exists?(render(socket), "#chat-stop-turn[phx-value-agent=scout]")
    assert text(render(socket), "#chat-turn-previous") =~ "could not reply"
    socket = reply_progress(socket, "turn", {:start, "stream"})
    socket = reply_progress(socket, "turn", {:text, "stream", "Reviewing..."})
    assert text(render(socket), "#chat-reply-preview") =~ "Reviewing..."

    expect(Link, :chat, fn
      %{operation: "chat.cancel", target: @agent}, {:cancel, @agent, @room, "turn"} ->
        {:error, :not_running}
    end)

    expect(Link, :chat, fn
      %{operation: "chat.turn", target: @agent}, {:turn, @agent, @room, "turn"} ->
        {:ok, %{"status" => "completed"}}
    end)

    late = event(socket, "stop-reply", params)
    assert Phoenix.Flash.get(late.assigns.flash, :info) == "The reply has already arrived."

    expect(Link, :chat, fn
      %{operation: "chat.cancel", target: @agent}, {:cancel, @agent, @room, "turn"} ->
        {:error, :not_running}
    end)

    expect(Link, :chat, fn
      %{operation: "chat.turn", target: @agent}, {:turn, @agent, @room, "turn"} ->
        {:error, :unavailable}
    end)

    assert flash(event(socket, "stop-reply", params)) == "This reply could not be stopped."

    expect(Link, :chat, fn
      %{operation: "chat.cancel", target: @agent}, {:cancel, @agent, @room, "turn"} ->
        {:ok, %{}}
    end)

    expect(Link, :chat, fn {:private_reply_status, @owner, @room} ->
      {:ok, %{"replies" => [%{pending | "status" => "cancelled"}]}}
    end)

    cancelled = event(socket, "stop-reply", params) |> render()
    assert text(cancelled, "#chat-turn-turn") =~ "reply stopped"
    refute exists?(cancelled, "#chat-stop-turn")
    refute exists?(cancelled, "#chat-reply-preview")
  end

  test "marks unfinished Lua calls interrupted when the Operator reply ends" do
    pending = %{"turn_id" => "turn", "agent_id" => "operator", "status" => "pending"}
    socket = open(:operator, [], %{tests: [], next: nil}, [pending])
    running = %{id: "first", status: :running, script: "return 1"}
    finished = %{id: "second", status: :ok, script: "return 2"}

    socket =
      socket
      |> reply_progress("turn", {:lua_call, "message", running})
      |> reply_progress("turn", {:lua_call, "message", finished})
      |> event("show-lua-calls", %{"id" => "message"})

    assert text(render(socket), "#chat-lua-message-2 .chat-lua-status") == "Completed"

    expect(Link, :chat, fn
      %{operation: "chat.cancel", target: "operator"}, {:cancel, "operator", @room, "turn"} ->
        {:ok, %{}}
    end)

    expect(Link, :chat, fn {:operator_reply_status, @owner, @room} ->
      {:ok, %{"replies" => []}}
    end)

    stopped = event(socket, "stop-reply", %{"agent" => "operator", "turn" => "turn"})
    document = render(stopped)
    assert text(document, "#chat-lua-message-1 .chat-lua-status") == "Interrupted"
    assert text(document, "#chat-lua-message-2 .chat-lua-status") == "Completed"

    closed = event(stopped, "close-lua-calls", %{})
    refute exists?(render(closed), "#chat-lua-message-1")

    expect(Link, :chat, fn {:operator_lua_calls, @owner, @room, "saved"} ->
      {:ok, [finished]}
    end)

    document = render(event(closed, "show-lua-calls", %{"id" => "saved"}))
    assert text(document, "#chat-lua-saved-1 .chat-lua-status") == "Completed"

    expect(Link, :chat, fn {:operator_lua_calls, @owner, @room, "missing"} ->
      {:error, :unavailable}
    end)

    document = render(event(closed, "show-lua-calls", %{"id" => "missing"}))
    assert text(document, "#chat-lua-calls") =~ "Could not load Lua calls"
  end

  test "loads Link catalog results with the connected room context and shows an empty search" do
    socket = open(:group)
    context = %{principal: {:human, "owner"}}

    stub(Link, :authentication, fn
      {:chat_catalog_context, @scope, @room} -> {:ok, context}
      :sign_out_path -> "/sign-out"
    end)

    expect(Link, :catalog, fn %{principal: {:human, "owner"}, event_stream: "room-events"},
                              {:search, "history"} ->
      {:ok, %{"items" => [%{"id" => "chat.history", "description" => "Read messages"}]}}
    end)

    socket = assign(socket, room_subscription: {%{event_stream: "room-events"}, "sub", @room})
    params = %{"catalog" => %{"terms" => "history"}}
    found = event(socket, "search-link-operations", params)
    assert exists?(render(found), "#chat-link-catalog[open]")
    assert text(render(found), "li[id='chat-link-chat.history'] p") == "Read messages"

    expect(Link, :catalog, fn ^context, {:search, "starts"} -> {:ok, %{"items" => []}} end)
    unconnected = assign(socket, room_subscription: nil)
    empty = event(unconnected, "search-link-operations", %{"catalog" => %{"terms" => "starts"}})

    document = render(empty)
    assert exists?(document, "#chat-link-operations-empty")
    refute exists?(document, "li[id='chat-link-chat.history']")
    assert exists?(document, "#chat-link-catalog-form input[value=starts]")

    expect(Link, :catalog, fn ^context, {:search, "history"} -> {:error, :unavailable} end)
    failed = event(empty, "search-link-operations", params)
    assert flash(failed) == "Link operations could not be loaded."
    assert exists?(render(failed), "#chat-link-catalog-form input[value=starts]")
  end

  test "reloads editable draft fields on failure and reloads the approved draft after saving" do
    socket = open(:operator)

    draft = %{
      id: "draft",
      version: 2,
      approved: false,
      document: %{"id" => @agent, "name" => "Scout", "schedules" => [%{"job" => "Daily"}]},
      proposal: nil,
      model: "local:model",
      prompt: "Read the notes"
    }

    fields = %{"draft_id" => "draft", "version" => "2", "name" => "Review Scout"}
    params = %{"draft" => fields}

    expect(Link, :agents, 2, fn
      {:edit_draft, @owner, @room, "draft", 2, ^fields} ->
        {:error, %{issues: [%{message: "The name is too long."}]}}

      {:list_drafts, @owner, @room} ->
        {:ok, [draft]}
    end)

    failed = event(socket, "edit-agent-draft", params)
    assert flash(failed) == "The name is too long."
    document = render(failed)
    assert exists?(document, "#edit-agent-draft-draft input[name='draft[version]'][value='2']")
    assert text(document, "#agent-draft-draft") =~ "Read the notes"
    assert text(document, "#agent-draft-draft") =~ "Daily"

    revised = %{draft | document: %{draft.document | "name" => "Review Scout"}, version: 3}

    expect(Link, :agents, 2, fn
      {:edit_draft, @owner, @room, "draft", 2, ^fields} -> {:ok, revised}
      {:list_drafts, @owner, @room} -> {:ok, [revised]}
    end)

    saved = event(socket, "edit-agent-draft", params)
    assert Phoenix.Flash.get(saved.assigns.flash, :info) == "Draft updated."
    assert text(render(saved), "#agent-draft-draft h3") == "Review Scout"

    approved = revised |> Map.put(:approved, true) |> Map.put(:approved_revision, 4)

    expect(Link, :agents, 4, fn
      {:approve_draft, @owner, @room, "draft", 3} ->
        {:ok, %{definition_version: 4}}

      :list ->
        {:ok, [%{id: @agent, document: approved.document}]}

      {:list_drafts, @owner, @room} ->
        {:ok, [approved]}

      {:editor, @owner, @agent} ->
        {:ok, %{definition_version: 4, stream_version: 4, live_revision: nil}}
    end)

    saved = event(saved, "approve-agent-draft", %{"draft" => "draft", "version" => "3"})
    assert Phoenix.Flash.get(saved.assigns.flash, :info) == "Agent revision 4 approved."
    document = render(saved)
    assert exists?(document, "#agent-draft-draft[data-approved=true]")
    assert exists?(document, "#operator-open-test-draft[phx-value-agent=scout]")
    refute exists?(document, "#edit-agent-draft-draft")
  end

  test "keeps a draft actionable when an edit is stale or its Agent ID is in use" do
    socket = open(:operator)
    params = %{"draft" => %{"version" => "2", "draft_id" => "draft"}}

    for {reason, message} <- [
          {:draft_conflict, "The draft changed. Review the current draft."},
          {:agent_already_exists, "An Agent uses this ID. Change the ID and save the draft."}
        ] do
      expect(Link, :agents, fn {:edit_draft, @owner, @room, "draft", 2, _fields} ->
        {:error, reason}
      end)

      assert flash(event(socket, "edit-agent-draft", params)) == message
    end

    bad_version = put_in(params, ["draft", "version"], "2a")
    assert flash(event(socket, "edit-agent-draft", bad_version)) =~ "Check the draft fields"
  end

  test "refreshes an already answered card and shows the saved selection" do
    card = %{
      "kind" => "decision",
      "title" => "Publish?",
      "body" => "Review notes",
      "rows" => [],
      "options" => [%{"id" => "hold", "label" => "Hold"}],
      "can_respond" => true
    }

    initial = Map.put(message("card", "Decide whether to publish"), "interaction", card)
    socket = open(:group, [initial])
    assert exists?(render(socket), "#chat-card-card button[phx-value-option=hold]")

    expect(Link, :chat, 2, fn
      %{operation: "chat.card.respond", target: @room},
      {:respond_to_card, @room, "card", "hold"} ->
        {:error, %{"code" => "interaction_already_answered"}}

      %{operation: "chat.message.get", target: @room}, {:get_message, @room, "card"} ->
        {:ok, Map.put(initial, "interaction", Map.put(card, "selected", "Hold"))}
    end)

    answered = event(socket, "respond-to-card", %{"message" => "card", "option" => "hold"})
    document = render(answered)
    assert text(document, "#chat-card-card .chat-interaction-selected strong") == "Hold"
    refute exists?(document, "#chat-card-card button[phx-value-option=hold]")
  end

  test "preserves an Operator run across a temporary poll failure and displays its next result" do
    socket = open(:operator, [], %{tests: [run("active", :running)], next: nil})
    token = make_ref()
    socket = assign(socket, operator_test_timer: token)

    assert {:noreply, ^socket} =
             ChatLive.handle_info({:poll_operator_tests, make_ref()}, socket)

    expect(Link, :agents, fn {:get_chat_test, @owner, @room, "active"} ->
      {:error, :unavailable}
    end)

    assert {:noreply, pending} = ChatLive.handle_info({:poll_operator_tests, token}, socket)
    assert exists?(render(pending), "#operator-test-active[data-status=running]")

    expect(Link, :agents, fn {:get_chat_test, @owner, @room, "active"} ->
      {:ok, run("active", :succeeded)}
    end)

    next = make_ref()

    assert {:noreply, finished} =
             ChatLive.handle_info(
               {:poll_operator_tests, next},
               assign(pending, operator_test_timer: next)
             )

    assert exists?(render(finished), "#operator-test-active[data-status=succeeded]")
  end

  test "releases a pending subscription if the room disappears before the stream opens" do
    socket = open(:group)
    connected = %{socket | transport_pid: self()}
    context = %{operation: "subscriptions.subscribe", target: @room}
    events = Map.put(context, :event_stream, "stream")
    expect(Link, :open_events, fn ^context -> {:ok, events} end)

    expect(Link, :subscriptions, fn ^events, {:subscribe_room, "chat.changed", @room} ->
      {:error, :room_not_found}
    end)

    expect(Link, :close_events, fn ^events -> :ok end)

    assert {:noreply, unavailable} = ChatLive.handle_params(%{"room" => @room}, "/", connected)
    assert {:live, :patch, %{to: "/tools/chat"}} = unavailable.redirected
    assert flash(unavailable) == "This conversation is unavailable."
  end

  test "shows who wrote search results and reports a room removed during history paging" do
    socket = open(:group, [message("recent", "Recent")])
    author = fn message, kind, id -> Map.put(message, "author", %{"kind" => kind, "id" => id}) end

    expect(Link, :chat, fn %{operation: "chat.search"}, {:search, @room, "notes", _opts} ->
      owner = author.(message("owner", "Review notes"), "human", "owner")
      schedule = author.(message("job", "Nightly notes"), "system", "scheduler")
      {:ok, %{"messages" => [owner, schedule], "next" => nil}}
    end)

    results = event(socket, "search-room", %{"search" => %{"terms" => "notes"}})
    assert text(render(results), "#search-owner strong") == "Owner"
    assert text(render(results), "#search-job strong") == "Schedule"

    expect(Link, :chat, fn %{operation: "chat.search"}, {:search, @room, "notes", _opts} ->
      {:error, :unavailable}
    end)

    failed = event(results, "search-room", %{"search" => %{"terms" => "notes"}})
    assert flash(failed) == "The search could not be completed."
    assert exists?(render(failed), "#search-job")

    expect(Link, :chat, fn
      %{operation: "chat.history"},
      {:history, @room, %{"before" => "gone", "timeline" => true}} ->
        {:error, %{"code" => "room_not_found"}}
    end)

    unavailable = event(assign(socket, older: "gone"), "older", %{})
    assert {:live, :patch, %{to: "/tools/chat"}} = unavailable.redirected
    assert flash(unavailable) == "This conversation is unavailable."
  end

  test "follows Link room events while connected and closes the subscription when leaving" do
    socket = open(:group)
    context = %{operation: "subscriptions.subscribe", target: @room}
    events = Map.put(context, :event_stream, "stream")
    expect(Link, :open_events, fn ^context -> {:ok, events} end)

    expect(Link, :subscriptions, fn ^events, {:subscribe_room, "chat.changed", @room} ->
      {:ok, %{"subscription_id" => "sub"}}
    end)

    connected = %{socket | transport_pid: self()}
    params = %{"room" => @room}
    assert {:noreply, connected} = ChatLive.handle_params(params, "/", connected)

    match = %{"room_id" => @room, "subscription_id" => "sub"}

    wrong = %{
      type: "jidoka.link.event.chat.changed",
      data: %{match | "subscription_id" => "other"}
    }

    assert {:noreply, ^connected} =
             ChatLive.handle_info({:jidoka_link_event, "stream", wrong}, connected)

    expect(Link, :chat, 2, fn
      %{operation: "chat.rooms.get", target: @room}, {:get, @room} ->
        {:ok, room(:group)}

      %{operation: "chat.history", target: @room}, {:history, @room, %{"timeline" => true}} ->
        {:ok, %{"messages" => [message("latest", "Refreshed")], "next" => nil}}
    end)

    signal = %{type: "jidoka.link.event.chat.changed", data: match}

    assert {:noreply, updated} =
             ChatLive.handle_info({:jidoka_link_event, "stream", signal}, connected)

    assert [["chat:updated", %{room_id: @room, last_message_id: "latest"}]] =
             Utils.get_push_events(updated)

    assert text(render(updated), "#messages-latest") =~ "Refreshed"

    expect(Link, :subscriptions, fn ^events, {:unsubscribe, "sub"} -> {:ok, %{}} end)
    expect(Link, :close_events, fn ^events -> :ok end)
    expect(Link, :chat, fn {:unsubscribe_reply_progress, @owner, @room} -> :ok end)

    assert {:noreply, left} = ChatLive.handle_params(%{}, "/", updated)
    assert exists?(render(left), "#chat-empty")
    refute exists?(render(left), "#chat-conversation")
  end

  defp open(kind, messages \\ [], tests \\ %{tests: [], next: nil}, replies \\ []) do
    flat? = kind in [:operator, :direct]
    room = room(kind)

    stub(Link, :authentication, fn
      {:chat_context, @scope, operation, target} -> {:ok, %{operation: operation, target: target}}
      :sign_out_path -> "/sign-out"
    end)

    stub(Link, :agents, fn
      :list ->
        {:ok,
         [
           %{id: "operator", document: %{"name" => "Operator"}},
           %{id: @agent, document: %{"name" => "Scout"}}
         ]}

      {:list_drafts, @owner, @room} ->
        {:ok, []}

      {:list_chat_tests, @owner, @room, nil} ->
        {:ok, tests}
    end)

    stub(Link, :onboarding, fn {:status, @owner} -> {:ok, %{agent_id: "operator"}} end)
    stub(Link, :system, fn :upgrade_status -> %{notification: nil} end)

    stub(Link, :inference, fn
      :dictation_limits -> %{bytes: 1_024, duration_ms: 500}
      :dictation_model -> nil
    end)

    stub(Link, :chat, fn
      :attachment_limits ->
        %{max_entries: 2, max_file_size: 1024}

      :operator_skills ->
        []

      {operation, @owner, @room}
      when operation in [:operator_reply_status, :private_reply_status] ->
        {:ok, %{"replies" => replies}}
    end)

    stub(Link, :chat, fn
      %{operation: "chat.rooms.list", target: :self}, {:list, %{}} ->
        {:ok, %{"rooms" => [room], "next" => nil}}

      %{operation: "chat.rooms.get", target: @room}, {:get, @room} ->
        {:ok, room}

      %{operation: "chat.history", target: @room}, {:history, @room, %{"timeline" => timeline}}
      when timeline != flat? ->
        {:ok, %{"messages" => messages, "root" => nil, "next" => nil}}
    end)

    socket = %Socket{
      assigns: %{__changed__: %{}, flash: %{}, live_action: :show},
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }

    socket = assign(socket, current_scope: @scope, jidoka_prefix: "/tools")
    {:ok, socket} = ChatLive.mount(%{}, %{}, socket)
    {:noreply, socket} = ChatLive.handle_params(%{"room" => @room}, "/", socket)
    socket
  end

  defp room(kind) do
    {room_kind, direct_agent, agents} =
      case kind do
        :operator -> {"dm", "operator", ["operator"]}
        :direct -> {"dm", @agent, [@agent]}
        :group -> {"group", nil, [@agent]}
      end

    %{
      "room_id" => @room,
      "title" => if(kind == :direct, do: "Direct message", else: "Operations"),
      "kind" => room_kind,
      "status" => "open",
      "direct_agent_id" => direct_agent,
      "owner" => %{"kind" => "human", "id" => "owner"},
      "agent_ids" => agents,
      "participants" => [%{"kind" => "human", "id" => "owner"}]
    }
  end

  defp message(id, text) do
    %{
      "message_id" => id,
      "text" => text,
      "author" => %{"kind" => "agent", "id" => @agent},
      "attachments" => [],
      "reply_count" => 0,
      "truncated" => false,
      "timestamp" => nil
    }
  end

  defp run(id, status) do
    %{
      id: id,
      status: status,
      agent_id: @agent,
      model: "model",
      revision: 3,
      input: "Review",
      rerun_of: nil
    }
  end

  defp event(socket, event, params) do
    {:noreply, socket} = ChatLive.handle_event(event, params, socket)
    socket
  end

  defp reply_progress(socket, turn, progress) do
    {:noreply, socket} =
      ChatLive.handle_info({:chat_reply_progress, @room, turn, progress}, socket)

    socket
  end

  defp render(socket),
    do: render_component(&ChatLive.render/1, socket.assigns) |> LazyHTML.from_fragment()

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp exists?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))

  defp flash(socket), do: Phoenix.Flash.get(socket.assigns.flash, :error)
end

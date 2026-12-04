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

  setup_all do
    :ok = Mimic.copy(Link)
  end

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

  defp open(kind, messages \\ [], tests \\ %{tests: [], next: nil}, replies \\ []) do
    operator? = kind == :operator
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
      :attachment_limits -> %{max_entries: 2, max_file_size: 1024}
      :operator_skills -> []
      {:operator_reply_status, @owner, @room} -> {:ok, %{"replies" => replies}}
    end)

    stub(Link, :chat, fn
      %{operation: "chat.rooms.list", target: :self}, {:list, %{}} ->
        {:ok, %{"rooms" => [room], "next" => nil}}

      %{operation: "chat.rooms.get", target: @room}, {:get, @room} ->
        {:ok, room}

      %{operation: "chat.history", target: @room}, {:history, @room, %{"timeline" => timeline}}
      when timeline != operator? ->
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
        :group -> {"group", nil, [@agent]}
      end

    %{
      "room_id" => @room,
      "title" => "Operations",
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

  defp render(socket),
    do: render_component(&ChatLive.render/1, socket.assigns) |> LazyHTML.from_fragment()

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp exists?(document, selector), do: Enum.count(LazyHTML.query(document, selector)) > 0

  defp flash(socket), do: Phoenix.Flash.get(socket.assigns.flash, :error)
end

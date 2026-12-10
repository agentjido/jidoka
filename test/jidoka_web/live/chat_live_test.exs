defmodule JidokaWeb.ChatLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaTest.Integration.Inference

  @room_prompt "@op What is the result of joining the words cedar and signal with a hyphen? Use uppercase and reply with just the result."
  @room_reply "CEDAR-SIGNAL"
  @private_prompt "Reply with exactly this word: cedar."
  @private_reply "cedar"
  @card_prompt "Present a decision card titled Weekly review with the question Which format should I prepare? Give these two buttons in order: Short summary, Detailed list. When I select one, return a summary card titled Review ready with a Format row set to the selected format. Use no tools."
  @card_choice "I selected “Short summary” on the “Weekly review” card."
  @decision_card """
  I can prepare the review.

  ```jidoka-card
  {"kind":"decision","title":"Weekly review","body":"Which format should I prepare?","options":["Short summary","Detailed list"]}
  ```
  """
  @summary_card """
  ```jidoka-card
  {"kind":"summary","title":"Review ready","body":"Here is your review.","rows":[{"label":"Format","value":"Short summary"}]}
  ```
  """

  test "links to the workbench tools and marks the active section", %{conn: conn} do
    for {path, label} <- [
          {~p"/chat", "Chat"},
          {~p"/agents", "Agents"},
          {~p"/settings", "Settings"},
          {~p"/actions", "Actions"},
          {~p"/system", "System"}
        ] do
      {:ok, view, _html} = live(conn, path)

      assert has_element?(
               view,
               ~s(nav[aria-label="Application"] a[href="#{path}"][aria-current=page]),
               label
             )

      assert has_element?(view, ~s(.jidoka-brand[href="/chat"]))
    end
  end

  test "creates a room and posts and opens a thread", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/chat")
    assert has_element?(view, "#chat-rooms-empty")

    view |> element("#chat-empty-new-room") |> render_click()
    view |> form("#chat-create-room", group: %{title: "Support"}) |> render_submit()
    assert has_element?(view, "#chat-post")
    assert has_element?(view, "#chat-rooms [aria-current=page]", "Support")

    assert has_element?(view, ~s(#chat-toggle-sidebar[aria-expanded="false"]))
    view |> element("#chat-toggle-sidebar") |> render_click()
    assert has_element?(view, ~s(#chat-toggle-sidebar[aria-expanded="true"]))

    view |> form("#chat-post", post: %{text: "Question"}) |> render_submit()
    assert has_element?(view, "#chat-transcript article")
    assert has_element?(view, "#chat-transcript article time[datetime]", "UTC")
    view |> element("a[id^='chat-thread-msg_']") |> render_click()

    assert has_element?(view, "#chat-thread-root")
    assert has_element?(view, "#chat-back-to-room")

    view
    |> form("#chat-post", post: %{text: "Follow-up"})
    |> render_submit()

    assert has_element?(view, "#chat-transcript article", "Follow-up")
    view |> element("#chat-back-to-room") |> render_click()
    assert has_element?(view, "#chat-transcript a[id^='chat-thread-msg_']", "1 reply")
  end

  @tag authenticated: false
  test "requires authentication", %{conn: conn} do
    assert {:error, {:redirect, %{to: _path}}} = live(conn, ~p"/chat")
  end

  test "adds a saved Agent to a group room", %{conn: conn} do
    id = "room-helper"
    document = JidokaTest.DefinitionFixtures.document(id, "Room helper")
    assert {:ok, _agent} = Jidoka.create_agent(document)

    {:ok, view, _html} = live(conn, ~p"/chat")
    view |> element("#chat-new-room") |> render_click()
    view |> form("#chat-create-room", group: %{title: "Support"}) |> render_submit()

    assert has_element?(view, "#chat-add-agent option[value='room-helper']")
    view |> form("#chat-add-agent", member: %{agent: id}) |> render_submit()

    refute has_element?(view, "#chat-add-agent")
  end

  test "searches room history and opens the complete Markdown of a long message", %{conn: conn} do
    {:ok, owner} = Jidoka.Accounts.owner()
    assert {:ok, room} = JidokaLink.chat({:create_group, owner, "Rich messages"})
    code = ~S(def ping, do: :pong)

    text =
      "Searchable detail\n\n" <>
        String.duplicate("Long message. ", 90) <>
        "\n\n| Name | Value |\n| --- | --- |\n| Reply | Pong |\n\n```elixir\n#{code}\n```\n" <>
        "<strong id=\"raw-message-html\">This markup is message data.</strong>"

    assert {:ok, _message} = JidokaLink.chat({:post, owner, room.id, %{text: text}, "long"})
    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")
    assert has_element?(view, "#chat-transcript button", "Read full message")

    view |> form("#chat-search-form", search: %{terms: "Searchable detail"}) |> render_submit()
    view |> element("#chat-search-results button") |> render_click()

    assert has_element?(view, "#chat-full-message table td", "Pong")
    assert has_element?(view, "#chat-full-message [data-chat-code] button", "Copy code")
    assert has_element?(view, "#chat-full-message pre code")
    refute has_element?(view, "#raw-message-html")
  end

  test "finds Link operations for the current room", %{conn: conn} do
    {:ok, owner} = Jidoka.Accounts.owner()
    {:ok, room} = JidokaLink.chat({:create_group, owner, "Link catalog"})
    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")

    view |> form("#chat-link-catalog-form", catalog: %{terms: "chat.history"}) |> render_submit()
    assert has_element?(view, "#chat-link-operations li", "chat.history")

    view |> form("#chat-link-catalog-form", catalog: %{terms: "chat.start"}) |> render_submit()
    assert has_element?(view, "#chat-link-operations li", "No matching operations.")
  end

  test "loads another page of room search results", %{conn: conn} do
    {:ok, owner} = Jidoka.Accounts.owner()
    {:ok, room} = JidokaLink.chat({:create_group, owner, "Search pages"})

    for index <- 1..11 do
      assert {:ok, _message} =
               JidokaLink.chat(
                 {:post, owner, room.id, %{text: "Needle result #{index}."}, "needle-#{index}"}
               )
    end

    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")
    view |> form("#chat-search-form", search: %{terms: "Needle"}) |> render_submit()
    refute has_element?(view, "#chat-search-results button", "Needle result 1.")
    assert has_element?(view, "#chat-search-results button", "Needle result 11.")

    view |> element("#chat-more-search-results") |> render_click()
    assert has_element?(view, "#chat-search-results button", "Needle result 1.")
    assert has_element?(view, "#chat-search-results button", "Needle result 11.")
    refute has_element?(view, "#chat-more-search-results")
  end

  @tag authenticated: false
  test "The Operator reads an accessible room through Lua and Link", %{conn: conn} do
    Mimic.set_mimic_global()
    caller = self()
    model = "openai:gpt-5-mini"
    note = "The field notebook is in drawer nine."

    {:ok, owner} = register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "The Operator", model, probe: fn ^model -> :ok end)

    assert {:ok, %{id: history_room}} = JidokaLink.chat({:create_group, owner, "Field notes"})
    assert {:ok, _room} = JidokaLink.chat({:add_agent, owner, history_room, "operator"})

    assert {:ok, _message} =
             JidokaLink.chat({:post, owner, history_room, %{text: note}, "field-note"})

    Mimic.expect(ReqLLM, :stream_text, 2, fn model, context, opts ->
      messages = ReqLLM.Context.to_list(context)

      {reason, message} =
        case Enum.find(messages, &(&1.role == :tool)) do
          nil ->
            send(caller, {:offered_tools, Enum.map(opts[:tools], & &1.name)})

            call =
              ReqLLM.ToolCall.new(
                "read-field-notes",
                "run_lua",
                Jason.encode!(%{
                  script: """
                  return assert(call("chat.history", {room_id = "#{history_room}", limit = 1}))
                  """
                })
              )

            {:tool_calls, ReqLLM.Context.assistant("", tool_calls: [call])}

          %{tool_call_id: id, content: content} ->
            result = Enum.map_join(content, & &1.text)
            send(caller, {:history_result, id, result})
            reply = if String.contains?(result, note), do: note, else: "The note is missing."
            {:stop, ReqLLM.Context.assistant(reply)}
        end

      JidokaTest.InferenceStream.reply(model, context, reason, message)
    end)

    conn =
      conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

    assert {:ok, %{id: dm}} = JidokaLink.chat({:open_agent_dm, owner, "operator"})
    {:ok, view, _html} = live_dm(conn)

    view
    |> form("#chat-post",
      post: %{text: "Find the latest note in room #{history_room}."}
    )
    |> render_submit()

    refute_patched(view)
    assert :ok = JidokaLink.chat({:subscribe, owner, dm})
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:offered_tools, ["run_lua", "load_skill", "repair_with_history"]}, 5_000

    assert_receive {:history_result, "read-field-notes", result}, 5_000
    assert result =~ note
    assert_receive {:chat_changed, ^dm}, 5_000

    assert {:ok, %{messages: [_, %{id: reply_id, author: %{id: "operator"}, text: ^note}]}} =
             JidokaLink.chat({:history, owner, dm, {:room, []}})

    assert_push_event(view, "chat:updated", %{room_id: ^dm, last_message_id: ^reply_id})
    assert has_element?(view, "#chat #messages-#{reply_id}", note)
  end

  @tag authenticated: false
  test "shows Operator text during a stream and replaces it with the saved reply", %{conn: conn} do
    Mimic.set_mimic_global()
    caller = self()
    model = "openai:gpt-5-mini"

    Mimic.expect(ReqLLM, :stream_text, fn model, context, _opts ->
      first = [
        ReqLLM.StreamChunk.thinking("Private reasoning"),
        ReqLLM.StreamChunk.text("**The first line.**")
      ]

      last =
        Stream.map([" The last line."], fn text ->
          send(caller, {:stream_waiting, self()})

          receive do
            :complete_stream -> ReqLLM.StreamChunk.text(text)
          after
            5_000 -> raise "The test did not release the model stream"
          end
        end)

      JidokaTest.InferenceStream.response(model, context, Stream.concat(first, last))
    end)

    {:ok, owner} = register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "The Operator", model, probe: fn ^model -> :ok end)

    conn =
      conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

    assert {:ok, %{id: room}} = JidokaLink.chat({:open_agent_dm, owner, "operator"})
    {:ok, view, _html} = live_dm(conn)
    view |> form("#chat-post", post: %{text: "Reply in two parts."}) |> render_submit()
    refute_patched(view)
    assert has_element?(view, "#chat-transcript [data-chat-message]", "Reply in two parts.")
    refute has_element?(view, "#chat-thread-root")
    assert :ok = JidokaLink.chat({:subscribe, owner, room})
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:stream_waiting, model_worker}, 5_000
    assert has_element?(view, "#chat-reply-preview", "**The first line.**")
    refute has_element?(view, "#chat-reply-preview", "Private reasoning")

    assert {:ok, %{messages: [%{text: "Reply in two parts."}]}} =
             JidokaLink.chat({:history, owner, room, {:room, []}})

    send(model_worker, :complete_stream)
    assert_receive {:chat_changed, ^room}, 5_000

    assert {:ok, %{messages: [_, %{id: reply_id, text: "**The first line.** The last line."}]}} =
             JidokaLink.chat({:history, owner, room, {:room, []}})

    assert_push_event(view, "chat:updated", %{room_id: ^room, last_message_id: ^reply_id})
    refute has_element?(view, "#chat-reply-preview")
    assert has_element?(view, "#chat-transcript #messages-#{reply_id} strong", "The first line.")
    assert has_element?(view, "#chat-transcript #messages-#{reply_id}", "The last line.")
  end

  describe "Operator conversations" do
    setup {Inference, :setup}

    @tag authenticated: false,
         model_replies: [{@card_choice, @summary_card}, {@card_prompt, @decision_card}]
    test "renders model cards, sends one choice, and restores the selected state", %{
      conn: conn,
      inference: inference
    } do
      {:ok, owner} = register_incomplete_user()
      model = inference.model

      assert {:ok, %{agent_id: "operator"}} =
               Jidoka.finish_onboarding(owner, "The Operator", model, probe: fn ^model -> :ok end)

      conn =
        conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

      assert {:ok, %{id: room}} = JidokaLink.chat({:open_agent_dm, owner, "operator"})
      {:ok, view, _html} = live_dm(conn)
      view |> form("#chat-post", post: %{text: @card_prompt}) |> render_submit()
      assert :ok = JidokaLink.chat({:subscribe, owner, room})
      Jidoka.StorageCase.start_chat_runtime!()

      assert_receive {:chat_changed, ^room}, inference.event_timeout

      assert {:ok, %{messages: [prompt, card]}} =
               JidokaLink.chat({:history, owner, room, {:room, []}})

      assert card.interaction["title"] == "Weekly review"
      assert card.interaction["can_respond"]

      assert {:error, :invalid_chat_interaction} =
               Jidoka.respond_to_chat_card(owner, room, prompt.id, "1")

      assert {:error, :invalid_chat_interaction} =
               Jidoka.respond_to_chat_card(owner, room, card.id, "3")

      selector = "#chat-card-#{card.id}"
      assert has_element?(view, "#{selector} strong", "Weekly review")
      assert has_element?(view, "#{selector} button", "Detailed list")
      refute has_element?(view, "#messages-#{card.id}", "```jidoka-card")

      view |> element("#{selector} button", "Short summary") |> render_click()
      assert has_element?(view, "#{selector} [role=status]", "Short summary")
      refute has_element?(view, "#{selector} button")

      assert_receive {:chat_changed, ^room}, inference.event_timeout
      assert_receive {:chat_changed, ^room}, inference.event_timeout

      assert {:ok, %{messages: [_, _, response, summary]}} =
               JidokaLink.chat({:history, owner, room, {:room, []}})

      assert response.reply_to_id == card.id
      assert response.text == @card_choice
      assert summary.author.id == "operator"
      assert {:ok, %{id: response_id}} = Jidoka.respond_to_chat_card(owner, room, card.id, "1")
      assert response_id == response.id

      assert {:error, :interaction_already_answered} =
               Jidoka.respond_to_chat_card(owner, room, card.id, "2")

      {:ok, reopened, _html} = live_dm(conn)
      assert has_element?(reopened, "#{selector} [role=status]", "Short summary")
      assert has_element?(reopened, "#chat-card-#{summary.id} strong", "Review ready")
      assert has_element?(reopened, "#chat-card-#{summary.id} dd", "Short summary")
    end

    @tag authenticated: false, model_replies: [{@private_prompt, @private_reply}]
    test "receives and reopens a private Agent reply through Link", %{
      conn: conn,
      inference: inference
    } do
      {:ok, owner} = register_incomplete_user()
      model = inference.model

      assert {:ok, %{agent_id: "operator"}} =
               Jidoka.finish_onboarding(owner, "Private Operator", model,
                 probe: fn ^model -> :ok end
               )

      conn =
        conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

      assert {:ok, %{id: dm_id}} = JidokaLink.chat({:open_agent_dm, owner, "operator"})
      {:ok, view, _html} = live(conn, ~p"/chat")
      view |> element("#chat-operator") |> render_click()
      assert_patch(view, ~p"/chat/dm/operator")
      assert_patch(view, ~p"/chat/#{dm_id}")
      assert has_element?(view, "#chat #chat-post")

      assert has_element?(view, "#chat-post [data-suggestion-group='$']", "$build-agent")
      assert has_element?(view, "#chat-post [data-suggestion-group='$']", "$improve-agent")
      assert has_element?(view, "#chat #chat-scroll-#{dm_id}[data-room-id='#{dm_id}']")
      refute has_element?(view, "#chat-start-private")
      room_id = dm_id
      view |> form("#chat-post", post: %{text: @private_prompt}) |> render_submit()
      refute_patched(view)
      assert has_element?(view, "#chat-transcript [data-chat-message]", @private_prompt)
      refute has_element?(view, "#chat-transcript a[href*='thread=']")
      assert has_element?(view, "#chat-reply-statuses li", "Private Operator is working")
      assert :ok = JidokaLink.chat({:subscribe, owner, room_id})
      Jidoka.StorageCase.start_chat_runtime!()
      assert_receive {:chat_changed, ^room_id}, inference.event_timeout

      context = %{principal: {:human, owner.id}, grants: MapSet.new([{"chat.history", room_id}])}

      assert {:ok,
              %{
                "messages" => [
                  %{"message_id" => root_id, "text" => @private_prompt},
                  %{"message_id" => reply_id, "text" => reply}
                ]
              }} = JidokaLink.chat(context, {:history, room_id})

      assert String.trim(reply) == @private_reply
      assert_push_event(view, "chat:updated", %{room_id: ^room_id, last_message_id: ^reply_id})
      assert has_element?(view, "#messages-#{reply_id}", @private_reply)

      {:ok, reopened, _html} = live(conn, ~p"/chat/#{room_id}?#{%{thread: root_id}}")
      assert has_element?(reopened, "#chat-transcript #messages-#{root_id}", @private_prompt)
      refute has_element?(reopened, "#chat-thread-root")
      assert has_element?(reopened, "#chat #messages-#{reply_id}", @private_reply)
      refute has_element?(reopened, "#chat-reply-statuses")
    end

    @tag authenticated: false, model_replies: [{@room_prompt, @room_reply}]
    test "shows the reply from a room mention through Link", %{conn: conn, inference: inference} do
      {:ok, owner} = register_incomplete_user()
      model = inference.model

      assert {:ok, %{agent_id: "operator"}} =
               Jidoka.finish_onboarding(owner, "Room Operator", model,
                 probe: fn ^model -> :ok end
               )

      conn =
        conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

      {:ok, view, _html} = live(conn, ~p"/chat")
      view |> element("#chat-new-room") |> render_click()
      view |> form("#chat-create-room", group: %{title: "Room check"}) |> render_submit()
      assert "/chat/" <> room_id = assert_patch(view)

      refute has_element?(view, "#chat-operator-mention-hint")
      view |> form("#chat-post", post: %{text: "@op before joining"}) |> render_submit()

      assert has_element?(view, "#chat-add-agent option[value='operator']", "Room Operator")
      view |> form("#chat-add-agent", member: %{agent: "operator"}) |> render_submit()

      assert {:ok, %{agents: [%{agent_id: "operator", response_policy: :mentioned}]}} =
               JidokaLink.chat({:get, owner, room_id})

      assert has_element?(view, "#chat-operator-mention-hint", "@op")

      assert has_element?(
               view,
               "#chat-post [data-chat-editor-root][data-describedby='chat-operator-mention-hint']"
             )

      refute has_element?(view, "#chat-post [data-suggestion-group='$']")

      assert has_element?(
               view,
               "#chat-post [data-suggestion-group='@'] [data-suggestion-value=operator]"
             )

      assert has_element?(view, "#chat-post [data-mention-select] option[value='operator']")

      view |> form("#chat-post", post: %{text: "Try user@op.example or @ops."}) |> render_submit()
      refute has_element?(view, "#chat-thread-root")

      assert {:ok, %{messages: posts}} =
               JidokaLink.chat({:history, owner, room_id, {:timeline, []}})

      assert length(posts) == 2

      for %{id: id} <- posts do
        assert {:ok, %{metadata: metadata}} =
                 JidokaLink.chat({:history, owner, room_id, {:message, id}})

        assert Map.get(metadata, "mentions", []) == []
      end

      assert :ok = JidokaLink.chat({:subscribe, owner, room_id})
      view |> form("#chat-post", post: %{text: @room_prompt}) |> render_submit()
      thread_path = assert_patch(view)

      %{"thread" => root_id} =
        thread_path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      assert thread_path == ~p"/chat/#{room_id}?#{%{thread: root_id}}"
      assert has_element?(view, "#chat-thread-root", @room_prompt)
      assert has_element?(view, "#chat-reply-statuses li", "Room Operator is working")

      assert {:ok, %{metadata: %{"mentions" => [%{"kind" => "agent", "id" => "operator"}]}}} =
               JidokaLink.chat({:history, owner, room_id, {:message, root_id}})

      assert_receive {:chat_changed, ^room_id}
      Jidoka.StorageCase.start_chat_runtime!()
      assert_receive {:chat_changed, ^room_id}, inference.event_timeout

      assert {:error, :realm_not_found} = Jidoka.get_realm("default")

      assert {:ok,
              %{
                messages: [
                  %{
                    id: reply_id,
                    author: %{kind: :agent, id: "operator"},
                    thread_id: ^root_id,
                    reply_to_id: ^root_id,
                    text: reply
                  }
                ]
              }} = JidokaLink.chat({:history, owner, room_id, {:thread, root_id, []}})

      assert String.trim(reply) == @room_reply
      assert {:ok, [%{model: ^model, status: :ok}]} = Jidoka.Inference.list_usage(1)

      {:ok, reopened, _html} = live(conn, thread_path)
      reply_selector = "#chat-transcript #messages-#{reply_id}"
      assert_push_event(view, "chat:updated", %{room_id: ^room_id, last_message_id: ^reply_id})
      assert has_element?(view, reply_selector, @room_reply)
      assert has_element?(reopened, reply_selector, @room_reply)
      refute has_element?(reopened, "#chat-reply-statuses")
    end
  end

  test "opens the same Agent DM from the Agent page and the sidebar", %{conn: conn} do
    id = "room-helper"
    document = JidokaTest.DefinitionFixtures.document(id, "Room helper")
    assert {:ok, _agent} = Jidoka.create_agent(document)

    {:ok, view, _html} = live(conn, ~p"/agents/#{id}")
    view |> element("#open-agent-chat") |> render_click()
    assert {path, _flash} = assert_redirect(view)

    {:ok, chat, _html} = live(conn, path)
    assert has_element?(chat, "#chat-conversation h1", "Room helper")

    assert has_element?(
             chat,
             "#chat-agents #chat-agent-room-helper[aria-current=page]",
             "Room helper"
           )

    refute has_element?(chat, "#chat-rooms a")

    chat |> element("#chat-new-room") |> render_click()
    chat |> form("#chat-create-room", group: %{title: "Support"}) |> render_submit()
    assert has_element?(chat, "#chat-rooms [aria-current=page]", "Support")
    refute has_element?(chat, "#chat-agents [aria-current=page]")

    chat |> element("#chat-agent-room-helper") |> render_click()
    assert_patch(chat, path)

    assert has_element?(
             chat,
             "#chat-agents #chat-agent-room-helper[aria-current=page]",
             "Room helper"
           )

    refute has_element?(chat, "#chat-rooms [aria-current=page]")
    refute has_element?(chat, "#chat-direct-messages")
  end

  test "opens an Agent's one direct message from the sidebar and prompts it", %{conn: conn} do
    id = "fresh-agent"

    assert {:ok, _agent} =
             Jidoka.create_agent(JidokaTest.DefinitionFixtures.document(id, "Fresh Agent"))

    {:ok, view, _html} = live(conn, ~p"/chat")

    view |> element("#chat-agent-fresh-agent") |> render_click()
    dm = assert_patch(view)
    assert "/chat/room_dm_" <> _ = dm
    refute has_element?(view, "#chat-agent-chats")
    assert has_element?(view, "#chat-conversation h1", "Fresh Agent")
    assert has_element?(view, "#chat-agent-fresh-agent[aria-current=page]")
    refute has_element?(view, "#chat-direct-messages")
    view |> form("#chat-post", post: %{text: "Start here"}) |> render_submit()
    assert has_element?(view, "#chat-transcript", "Start here")
    refute has_element?(view, "#chat-thread-root")
    assert has_element?(view, "#chat-reply-statuses li", "Fresh Agent is working")

    # The Agent address opens the same room.
    assert {:error, {:live_redirect, %{to: ^dm}}} = live(conn, ~p"/chat/dm/fresh-agent")
    {:ok, reopened, _html} = live(conn, dm)
    assert has_element?(reopened, "#chat-transcript", "Start here")
  end

  test "keeps separate Chats from earlier versions in the sidebar", %{conn: conn} do
    alias Jidoka.Chat.{Domain, Membership, Room, RoomSettings}

    {:ok, owner} = Jidoka.Accounts.owner()

    assert {:ok, _} =
             Jidoka.create_agent(JidokaTest.DefinitionFixtures.document("helper", "Helper"))

    assert {:ok, canonical} = Jidoka.open_agent_chat(owner, "helper")

    room = "room_conversation_earlier"
    owner_key = "human:" <> owner.id
    keys = ["agent:helper", owner_key]
    opts = [domain: Domain, authorize?: false, action: :create]
    Ash.create!(Room, %{id: room, owner_user_id: owner.id, title: "Direct message"}, opts)

    Ash.create!(
      RoomSettings,
      %{
        room_id: room,
        kind: :dm,
        owner_key: owner_key,
        access: :invite_only,
        participants: %{"keys" => keys, "target_agent_id" => "helper"},
        definition_key: "jidoka/conversation"
      },
      opts
    )

    for key <- keys, do: Ash.create!(Membership, %{room_id: room, principal_key: key}, opts)
    assert {:ok, _} = Jidoka.post_chat_message(owner, room, "Earlier discussion")

    {:ok, view, _html} = live(conn, ~p"/chat")
    refute has_element?(view, ~s(#chat-rooms a[href="/chat/#{canonical.id}"]))

    view
    |> element(~s(#chat-rooms a[href="/chat/#{room}"]), "Earlier chat with Helper")
    |> render_click()

    assert_patch(view, ~p"/chat/#{room}")
    assert has_element?(view, "#chat-transcript", "Earlier discussion")
    refute has_element?(view, "#chat-agent-helper[aria-current=page]")
  end

  test "stops a pending Agent reply through Link", %{conn: conn} do
    id = "stop-agent"

    assert {:ok, _agent} =
             Jidoka.create_agent(JidokaTest.DefinitionFixtures.document(id, "Stop Agent"))

    {:ok, view, _html} = live(conn, ~p"/chat")

    view |> element("#chat-agent-stop-agent") |> render_click()
    view |> form("#chat-post", post: %{text: "Cancel this reply"}) |> render_submit()

    assert has_element?(view, "#chat-reply-statuses li", "Stop Agent is working")
    view |> element("#chat-reply-statuses button", "Stop reply") |> render_click()
    assert has_element?(view, "#chat-reply-statuses li", "reply stopped")
    refute has_element?(view, "#chat-reply-statuses button")
  end

  test "keeps loaded history when new messages arrive", %{conn: conn} do
    {:ok, owner} = Jidoka.Accounts.owner()
    {:ok, room} = JidokaLink.chat({:create_group, owner, "History"})

    [oldest | _] =
      for index <- 1..21 do
        {:ok, message} =
          JidokaLink.chat(
            {:post, owner, room.id, %{text: "Message #{index}"}, "history-#{index}"}
          )

        message
      end

    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")
    selector = "#chat-transcript #messages-#{oldest.id}"
    refute has_element?(view, selector)
    view |> element("#chat-older") |> render_click()
    assert has_element?(view, selector)
    refute has_element?(view, "#chat-older")

    assert {:ok, new_message} =
             JidokaLink.chat({:post, owner, room.id, %{text: "New message"}, "history-new"})

    room_id = room.id
    message_id = new_message.id
    assert_push_event(view, "chat:updated", %{room_id: ^room_id, last_message_id: ^message_id})
    assert has_element?(view, "#chat-transcript #messages-#{new_message.id}")
    assert has_element?(view, selector)
    refute has_element?(view, "#chat-older")
  end

  test "keeps older sidebar entries when opening a room", %{conn: conn} do
    {:ok, owner} = Jidoka.Accounts.owner()

    rooms =
      for index <- 1..27 do
        {:ok, room} = JidokaLink.chat({:create_group, owner, "Room #{index}"})
        room
      end

    [previous, last] = rooms |> Enum.sort_by(& &1.id) |> Enum.take(-2)
    selector = "#chat-rooms a[href='#{~p"/chat/#{last.id}"}']"
    previous_selector = "#chat-rooms a[href='#{~p"/chat/#{previous.id}"}']"
    {:ok, view, _html} = live(conn, ~p"/chat")
    refute has_element?(view, selector)
    view |> element("#chat-more-rooms") |> render_click()
    assert has_element?(view, selector)
    view |> element(selector) |> render_click()
    assert has_element?(view, selector <> "[aria-current=page]")
    assert has_element?(view, previous_selector)
  end
end

defmodule JidokaWeb.ChatAttachmentsTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias AshAuthentication.Phoenix.Plug, as: AuthPlug

  @text "Room attachment proof\n"
  @model "openai:gpt-5-mini"
  @image Base.decode64!(
           "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aID0AAAAASUVORK5CYII="
         )

  test "sends attachments without a caption and opens them after a fresh mount", %{conn: conn} do
    {:ok, owner} = Jidoka.Accounts.owner()
    {:ok, room} = JidokaLink.chat({:create_group, owner, "Attachments"})
    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")

    files =
      file_input(view, "#chat-post", :attachments, [
        %{name: "proof.txt", content: @text, type: "text/plain"},
        %{name: "proof.png", content: @image, type: "image/png"}
      ])

    assert render_upload(files, "proof.txt")
    assert render_upload(files, "proof.png")
    assert has_element?(view, "#chat-pending-attachments button[aria-label='Remove proof.png']")

    view |> form("#chat-post", post: %{text: ""}) |> render_submit()
    refute has_element?(view, "#chat-pending-attachments")

    assert {:ok, %{messages: [%{id: id, text: "", attachments: attachments}]}} =
             JidokaLink.chat({:history, owner, room.id, {:timeline, []}})

    assert [%{filename: "proof.txt"} = text, %{filename: "proof.png"} = image] = attachments

    text_path = ~p"/chat/#{room.id}/messages/#{id}/attachments/#{text.id}"
    image_path = ~p"/chat/#{room.id}/messages/#{id}/attachments/#{image.id}"

    {:ok, reloaded, _html} = live(conn, ~p"/chat/#{room.id}")
    assert has_element?(reloaded, "#chat-transcript a[href='#{text_path}']", "Open proof.txt")
    assert has_element?(reloaded, "#chat-transcript img[src='#{image_path}']")

    text_response = get(conn, text_path)
    assert response(text_response, 200) == @text
    assert ["text/plain; charset=utf-8"] = get_resp_header(text_response, "content-type")

    image_response = get(conn, image_path)
    assert response(image_response, 200) == @image
    assert ["image/png"] = get_resp_header(image_response, "content-type")

    {:ok, other_room} = JidokaLink.chat({:create_group, owner, "Other room"})
    wrong_room_path = ~p"/chat/#{other_room.id}/messages/#{id}/attachments/#{image.id}"
    assert conn |> get(wrong_room_path) |> response(404)
    assert build_conn() |> get(image_path) |> response(404)
  end

  test "keeps a single post on retry and serves active file types as downloads", %{conn: conn} do
    {:ok, owner} = Jidoka.Accounts.owner()
    {:ok, room} = JidokaLink.chat({:create_group, owner, "Downloads"})
    html = "<!doctype html><h1>Attachment content</h1>"
    attrs = %{text: "See attached", attachments: [%{filename: "proof.html", bytes: html}]}

    assert {:ok, %{id: id}} = JidokaLink.chat({:post, owner, room.id, attrs, "upload-retry"})
    assert {:ok, %{id: ^id}} = JidokaLink.chat({:post, owner, room.id, attrs, "upload-retry"})

    assert {:ok, %{messages: [%{id: ^id, text: "See attached", attachments: [file]}]}} =
             JidokaLink.chat({:history, owner, room.id, {:timeline, []}})

    refute file.inline?

    assert {:error, :room_not_found} =
             JidokaLink.chat(
               {:history, {:human, "other-member"}, room.id, {:attachment, id, file.id}}
             )

    download = get(conn, ~p"/chat/#{room.id}/messages/#{id}/attachments/#{file.id}")
    assert response(download, 200) == html

    assert ["attachment; filename=\"proof.html\""] =
             get_resp_header(download, "content-disposition")

    assert ["application/octet-stream"] = get_resp_header(download, "content-type")
    assert ["nosniff"] = get_resp_header(download, "x-content-type-options")
  end

  @tag authenticated: false
  test "passes room file text and image bytes to Operator for a typed mention",
       %{conn: conn} = tags do
    Mimic.set_mimic_global(tags)
    test = self()

    Mimic.stub(ReqLLM, :generate_text, fn @model, context, _opts ->
      parts = context |> ReqLLM.Context.to_list() |> Enum.find(&(&1.role == :user))
      send(test, {:operator_input, parts.content})

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: @model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("I read both attachments.")
       }}
    end)

    {:ok, owner} = register_incomplete_user()

    assert {:ok, _setup} =
             Jidoka.finish_onboarding(owner, "Operator QA", @model, probe: fn @model -> :ok end)

    conn =
      conn |> init_test_session(%{}) |> AuthPlug.store_in_session(owner)

    {:ok, room} = JidokaLink.chat({:create_group, owner, "Operator reads files"})
    assert {:ok, _room} = JidokaLink.chat({:add_agent, owner, room.id, "operator"})
    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")
    assert has_element?(view, "#chat-post [contenteditable=true][role=textbox]")

    files =
      file_input(view, "#chat-post", :attachments, [
        %{name: "manifest.txt", content: @text, type: "text/plain"},
        %{name: "diagram.png", content: @image, type: "image/png"}
      ])

    assert render_upload(files, "manifest.txt")
    assert render_upload(files, "diagram.png")
    assert :ok = JidokaLink.chat({:subscribe, owner, room.id})

    view
    |> form("#chat-post", post: %{text: "@op What is in these attachments?"})
    |> render_submit()

    thread_path = assert_patch(view)

    %{"thread" => root_id} =
      thread_path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    room_id = room.id
    assert_receive {:chat_changed, ^room_id}
    Jidoka.StorageCase.start_chat_runtime!()
    image_url = "data:image/png;base64," <> Base.encode64(@image)

    assert_receive {:operator_input, parts}, 5_000
    assert Enum.any?(parts, &match?(%{type: :image_url, url: ^image_url}, &1))

    assert Enum.any?(parts, fn part ->
             with %{type: :text, text: text} <- part,
                  {:ok, %{"filename" => "manifest.txt", "text" => @text}} <- Jason.decode(text) do
               true
             else
               _other -> false
             end
           end)

    assert_receive {:chat_changed, ^room_id}, 5_000

    assert {:ok, %{messages: [%{id: reply_id}]}} =
             JidokaLink.chat({:history, owner, room_id, {:thread, root_id, []}})

    assert_push_event(view, "chat:updated", %{room_id: ^room_id, last_message_id: ^reply_id})

    assert has_element?(
             view,
             "#chat-transcript #messages-#{reply_id}",
             "I read both attachments."
           )
  end
end

defmodule JidokaWeb.ChatDictationTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @model "openai:whisper-1"
  @webm <<0x1A, 0x45, 0xDF, 0xA3, 0, 1>>
  @mp4 <<0, 0, 0, 20, "ftyp", "M4A ">>

  test "the owner can choose a transcription model separately", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    assert has_element?(view, "#dictation-settings-form")

    assert :ok = Jidoka.put_inference_provider_credential("openai", "dictation-test-key")
    assert :ok = Jidoka.put_inference_provider_credential("elevenlabs", "dictation-test-key")
    {:ok, view, _html} = live(conn, ~p"/settings")
    assert has_element?(view, "#dictation-settings-form option[value='#{@model}']")

    view |> form("#dictation-settings-form", dictation: %{model: @model}) |> render_submit()
    assert %{model: @model, provider: "OpenAI"} = Jidoka.dictation_model()
    assert {:error, :unsupported_model} = Jidoka.configure_dictation("openai:gpt-5-mini")

    view
    |> form("#dictation-settings-form", dictation: %{model: "elevenlabs:scribe_v2"})
    |> render_submit()

    assert %{model: "elevenlabs:scribe_v2", provider: "ElevenLabs"} = Jidoka.dictation_model()

    view |> form("#dictation-settings-form", dictation: %{model: ""}) |> render_submit()
    assert is_nil(Jidoka.dictation_model())
  end

  test "sends each supported container with its MIME type and keeps audio out of Chat",
       %{conn: conn} = tags do
    Mimic.set_mimic_global(tags)
    parent = self()

    Mimic.stub(ReqLLM, :transcribe, fn @model, {:binary, audio, type}, opts ->
      send(parent, {:transcribe, audio, type})
      assert opts[:max_retries] == 0
      {:ok, %{text: "  Dictated words  "}}
    end)

    configure_model()
    {:ok, owner} = Jidoka.Accounts.owner()
    {:ok, room} = JidokaLink.chat({:create_group, owner, "Dictation"})
    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")

    assert has_element?(view, "#chat-post-microphone")
    assert has_element?(view, "#chat-post [data-dictation-meter]")
    assert has_element?(view, "#chat-dictation-upload input[type=file]")

    draft = draft_id(view)

    for {ext, type, bytes} <- [
          {"webm", "audio/webm", @webm},
          {"mp4", "audio/mp4", @mp4}
        ] do
      id = new_recording(view, draft)
      filename = "#{id}.#{ext}"

      files =
        file_input(view, "#chat-dictation-upload", :dictation, [
          %{name: filename, type: type, content: bytes}
        ])

      assert render_upload(files, filename)
      assert_receive {:transcribe, ^bytes, ^type}

      assert_push_event view, "dictation:result", %{
        id: ^id,
        draft: ^draft,
        text: "Dictated words"
      }
    end

    assert {:ok, %{messages: []}} = JidokaLink.chat({:history, owner, room.id, {:timeline, []}})
  end

  test "cancels a pending transcript when the draft changes Chats", %{conn: conn} = tags do
    Mimic.set_mimic_global(tags)
    parent = self()

    Mimic.stub(ReqLLM, :transcribe, fn @model, _audio, _opts ->
      send(parent, {:transcribing, self()})

      receive do
        :finish -> {:ok, %{text: "Old Chat"}}
      end
    end)

    configure_model()
    {:ok, owner} = Jidoka.Accounts.owner()
    {:ok, room} = JidokaLink.chat({:create_group, owner, "First Chat"})
    {:ok, other} = JidokaLink.chat({:create_group, owner, "Second Chat"})
    {:ok, view, _html} = live(conn, ~p"/chat/#{room.id}")

    draft = draft_id(view)
    id = new_recording(view, draft)
    name = "#{id}.webm"

    files =
      file_input(view, "#chat-dictation-upload", :dictation, [
        %{name: name, type: "audio/webm", content: @webm}
      ])

    assert render_upload(files, name)
    assert_receive {:transcribing, pid}
    monitor = Process.monitor(pid)
    render_patch(view, ~p"/chat/#{other.id}")
    assert_receive {:DOWN, ^monitor, :process, ^pid, {:shutdown, :cancel}}
    refute_push_event view, "dictation:result", %{}
    refute draft_id(view) == draft
    assert_reply_for_stale_draft(view, draft)
  end

  test "rejects empty, oversized and unsupported uploads", _context do
    configure_model()
    assert {:error, :invalid_recording} = Jidoka.transcribe_dictation(@model, "", 1)
    assert {:error, :invalid_recording} = Jidoka.transcribe_dictation(@model, @webm, 90_001)
    assert {:error, :invalid_recording} = Jidoka.transcribe_dictation(@model, "plain text", 1)

    assert {:error, :invalid_recording} =
             Jidoka.transcribe_dictation(@model, :binary.copy(<<0>>, 5_000_001), 1)
  end

  defp configure_model do
    assert :ok = Jidoka.put_inference_provider_credential("openai", "dictation-test-key")
    assert :ok = Jidoka.configure_dictation(@model)
  end

  defp draft_id(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#chat-post input[name='post[retry]']")
    |> LazyHTML.attribute("value")
    |> List.first()
  end

  defp new_recording(view, draft) do
    id = Jido.Id.uuid7()
    render_hook(view, "begin-dictation", %{id: id, model: @model, draft: draft, duration: 700})
    assert_reply view, %{accepted: true}
    id
  end

  defp assert_reply_for_stale_draft(view, draft) do
    render_hook(view, "begin-dictation", %{
      id: Jido.Id.uuid7(),
      model: @model,
      draft: draft,
      duration: 700
    })

    assert_reply view, %{accepted: false}
  end
end

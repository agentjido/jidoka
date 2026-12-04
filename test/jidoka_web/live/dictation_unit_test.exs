defmodule JidokaWeb.DictationUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias JidokaLink, as: Link
  alias JidokaWeb.Chat.Dictation
  alias Phoenix.LiveView.{Socket, Utils}

  @moduletag :unit
  @model "openai:whisper-1"
  @id "00000000-0000-4000-8000-000000000001"
  @draft "new-post"

  setup_all do
    :ok = Mimic.copy(Link)
  end

  test "accepts only a current draft, valid recording ID and duration, and the configured model" do
    socket = mount()

    for invalid <- [
          %{"id" => "not-a-recording"},
          %{"draft" => "old-post"},
          %{"model" => "old-model"},
          %{"duration" => 0},
          %{"duration" => 1_001}
        ] do
      assert {:reply, %{accepted: false}, rejected} =
               Dictation.begin(socket, Map.merge(recording(), invalid))

      assert [] =
               Utils.get_push_events(
                 Dictation.finish(rejected, @id, {:ok, {:ok, "old transcript"}})
               )
    end

    assert {:reply, %{accepted: false}, ^socket} = Dictation.begin(socket, %{"id" => @id})
    assert {:reply, %{accepted: true}, active} = Dictation.begin(socket, recording())
    assert {:ok, %{id: @id}} = Map.fetch(active.assigns, :dictation_job)

    assert ^active = Dictation.cancel(active, "other-recording")
    cancelled = Dictation.cancel(active, @id)
    assert [] = Utils.get_push_events(Dictation.finish(cancelled, @id, {:ok, {:ok, "cancelled"}}))
  end

  test "delivers only the matching result and reports a model change without exposing errors" do
    assert {:reply, %{accepted: true}, active} = Dictation.begin(mount(), recording())
    assert ^active = Dictation.finish(active, "old-recording", {:ok, {:ok, "old transcript"}})

    success = Dictation.finish(active, @id, {:ok, {:ok, "Ready for review"}})

    assert [["dictation:result", %{id: @id, draft: @draft, text: "Ready for review"}]] =
             Utils.get_push_events(success)

    for {result, message} <- [
          {{:ok, {:error, :no_speech}}, "No speech was detected."},
          {{:ok, {:error, :invalid_recording}}, "could not read this recording"},
          {{:ok, {:error, :configuration_changed}}, "The transcription model changed."},
          {{:exit, {:provider_error, "private detail"}}, "could not transcribe the recording"}
        ] do
      finished = Dictation.finish(active, @id, result)

      assert [["dictation:result", %{id: @id, draft: @draft, error: error}]] =
               Utils.get_push_events(finished)

      assert error =~ message
      refute error =~ "private detail"
    end

    moved = Phoenix.Component.assign(active, :thread_id, "different-thread")
    assert [] = Utils.get_push_events(Dictation.finish(moved, @id, {:ok, {:ok, "old thread"}}))
  end

  defp mount do
    stub(Link, :inference, fn
      :dictation_limits -> %{bytes: 1_024, duration_ms: 1_000}
      :dictation_model -> %{model: @model}
    end)

    socket = %Socket{
      assigns: %{
        __changed__: %{},
        room: %{id: "room", status: :open},
        thread_id: nil,
        post_form: Phoenix.Component.to_form(%{"retry" => @draft}, as: :post)
      }
    }

    Dictation.mount(socket)
  end

  defp recording do
    %{"id" => @id, "draft" => @draft, "model" => @model, "duration" => 500}
  end
end

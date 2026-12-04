defmodule JidokaWeb.ChatAttachmentControllerTest do
  use ExUnit.Case, async: true
  use Mimic

  import Plug.Conn
  import Plug.Test

  alias JidokaLink, as: Link
  alias JidokaWeb.ChatAttachmentController

  @moduletag :unit
  @owner %{id: "owner"}
  @params %{"room" => "room", "message" => "message", "attachment" => "file"}

  setup_all do
    :ok = Mimic.copy(Link)
  end

  test "sends text as UTF-8 inline and serves other file types with the download disposition" do
    for {media_type, filename, inline?, disposition, content_type} <- [
          {"text/plain", "notes.txt", true, "inline", "text/plain; charset=utf-8"},
          {"text/html", "notes.html", false, "attachment", "text/html"}
        ] do
      expect(Link, :chat, fn {:history, @owner, "room", {:attachment, "message", "file"}} ->
        {:ok, %{bytes: "notes", media_type: media_type, filename: filename, inline?: inline?}}
      end)

      assert %{status: 200, resp_body: "notes"} = response = fetch_attachment()
      assert get_resp_header(response, "content-type") == [content_type]
      assert get_resp_header(response, "cache-control") == ["private, no-store"]
      assert get_resp_header(response, "x-content-type-options") == ["nosniff"]
      assert [header] = get_resp_header(response, "content-disposition")
      assert String.starts_with?(header, disposition <> ";")
      assert header =~ filename
    end
  end

  test "distinguishes storage failure from a missing or inaccessible attachment" do
    for {error, status, message} <- [
          {:attachment_storage_error, 503, "The attachment is unavailable."},
          {:not_a_member, 404, "Attachment not found."},
          {:attachment_not_found, 404, "Attachment not found."}
        ] do
      expect(Link, :chat, fn {:history, @owner, "room", {:attachment, "message", "file"}} ->
        {:error, error}
      end)

      assert %{status: ^status, resp_body: ^message} = fetch_attachment()
    end
  end

  defp fetch_attachment do
    conn(:get, "/chat/room/messages/message/attachments/file")
    |> assign(:jidoka_user, @owner)
    |> ChatAttachmentController.show(@params)
  end
end

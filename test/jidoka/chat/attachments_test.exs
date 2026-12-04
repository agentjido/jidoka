defmodule Jidoka.Chat.AttachmentsTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jido.Chat.{Content, Message}
  alias Jidoka.Chat.Attachments

  test "rejects unsafe names, oversized data, and too many files" do
    %{max_entries: max_entries, max_file_size: max_size} = Attachments.limits()

    for name <- ["", "  ", ".", "..", "../notes.txt", "dir\\notes.txt", "a\nb", <<255>>] do
      assert {:error, :invalid_chat_post} = Attachments.prepare([%{filename: name, bytes: "x"}])
    end

    for files <- [
          :invalid,
          [%{filename: "a.txt", bytes: [65]}],
          [%{filename: "a.txt", bytes: :binary.copy(<<0>>, max_size + 1)}],
          List.duplicate(%{filename: "a.txt", bytes: "x"}, max_entries + 1)
        ] do
      assert {:error, :invalid_chat_post} = Attachments.prepare(files)
    end
  end

  test "identifies images by signature and only displays safe text inline" do
    files = [
      %{filename: "capture.txt", bytes: <<137, "PNG\r\n", 26, "\n">>},
      %{filename: "notes.TXT", bytes: "Notes"},
      %{filename: "image.png", bytes: "Plain"},
      %{filename: "binary.txt", bytes: <<0>>},
      %{filename: "index.html", bytes: "<h1>Report</h1>"}
    ]

    assert {:ok, parts} = Attachments.prepare(files)
    message = message([Content.text("See files") | parts])

    assert [
             %{id: "1", media_type: "image/png", image?: true, inline?: true, size: 8},
             %{id: "2", media_type: "text/plain", image?: false, inline?: true, size: 5},
             %{id: "3", media_type: "application/octet-stream", inline?: false},
             %{id: "4", media_type: "application/octet-stream", inline?: false},
             %{id: "5", media_type: "application/octet-stream", inline?: false}
           ] = Attachments.describe(message)

    assert Attachments.text(message) == "See files"
    assert {:error, :attachment_not_found} = Attachments.fetch(message, "6")
  end

  test "recognizes JPEG, GIF, and WebP when the filename has no extension" do
    for {bytes, media_type} <- [
          {<<255, 216, 255>>, "image/jpeg"},
          {"GIF87a", "image/gif"},
          {"GIF89a", "image/gif"},
          {<<"RIFF", 0::32, "WEBP">>, "image/webp"}
        ] do
      assert {:ok, parts} = Attachments.prepare([%{filename: "image", bytes: bytes}])

      assert [%{media_type: ^media_type, image?: true, inline?: true}] =
               Attachments.describe(message(parts))
    end
  end

  defp message(parts) do
    Message.new(%{
      id: "post-1",
      room_id: "review",
      actor: %{kind: :human, id: "owner"},
      content: parts
    })
  end
end

defmodule Jidoka.Chat.Attachments do
  @moduledoc false

  alias Jido.Chat.{Content, FileSource, Media, Message, ResourceRef}
  alias Jidoka.Storage

  @client "jidoka.chat.attachments"
  @max_entries 5
  @max_file_size 10 * 1024 * 1024
  @binary_type "application/octet-stream"

  @doc "Lists the attachment limits for this instance."
  def limits, do: %{max_entries: @max_entries, max_file_size: @max_file_size}

  @doc "Validates the attachments before storage."
  def prepare(files) when is_list(files) and length(files) <= @max_entries do
    if Enum.all?(files, &valid?/1) do
      parts = Enum.with_index(files, 1) |> Enum.map(fn {file, index} -> part(file, index) end)
      {:ok, parts}
    else
      {:error, :invalid_chat_post}
    end
  end

  def prepare(_files), do: {:error, :invalid_chat_post}

  @doc "Saves prepared attachments in the object store."
  def store(files) do
    Enum.reduce_while(files, :ok, fn %{bytes: bytes}, :ok ->
      case Storage.put_object(bytes) do
        :ok -> {:cont, :ok}
        {:error, _reason} -> {:halt, {:error, :attachment_storage_error}}
      end
    end)
  end

  @doc "Builds the metadata for a stored attachment."
  def describe(%Message{content: parts}) do
    for part <- parts, {:ok, attachment, _digest} <- [describe_part(part)], do: attachment
  end

  @doc "Reads text content from an attachment when supported."
  def text(%Message{content: parts}) do
    parts
    |> Enum.reject(&match?({:ok, _, _}, describe_part(&1)))
    |> Enum.map(&Content.fallback_text/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  @doc "Reads a stored attachment by digest and name."
  def fetch(%Message{content: parts}, id) do
    Enum.find_value(parts, {:error, :attachment_not_found}, fn part ->
      case describe_part(part) do
        {:ok, %{id: ^id} = attachment, digest} ->
          read_attachment(attachment, digest)

        _other ->
          nil
      end
    end)
  end

  defp read_attachment(attachment, digest) do
    case Storage.get_object(digest, attachment.size) do
      {:ok, bytes} -> {:ok, Map.put(attachment, :bytes, bytes)}
      {:error, _reason} -> {:error, :attachment_storage_error}
    end
  end

  defp valid?(%{filename: filename, bytes: bytes})
       when is_binary(filename) and byte_size(filename) in 1..255 and is_binary(bytes) and
              byte_size(bytes) <= @max_file_size do
    String.valid?(filename) and String.trim(filename) != "" and
      filename not in [".", ".."] and not String.match?(filename, ~r/[\p{Cc}\/\\]/u)
  end

  defp valid?(_file), do: false

  defp part(%{filename: filename, bytes: bytes}, index) do
    type = media_type(filename, bytes)
    image? = String.starts_with?(type, "image/")

    ref = %{
      id: Storage.object_digest(bytes),
      client_id: @client,
      kind: if(image?, do: :media, else: :file),
      metadata: %{"index" => Integer.to_string(index), "size" => byte_size(bytes)}
    }

    source = FileSource.reference(ref, filename: filename, media_type: type)

    if image? do
      Content.media(%{kind: :image, source: source, name: filename, media_type: type})
    else
      Content.file(source)
    end
  end

  defp describe_part(%Content{kind: :media, media: %Media{kind: :image, source: source}}),
    do: describe_source(source, true)

  defp describe_part(%Content{kind: :file, file: source}), do: describe_source(source, false)
  defp describe_part(_part), do: :other

  defp describe_source(
         %FileSource{
           reference: %ResourceRef{
             client_id: @client,
             id: digest,
             metadata: %{"index" => index, "size" => size}
           },
           filename: filename,
           media_type: type
         },
         image?
       ) do
    {:ok,
     %{
       id: index,
       filename: filename,
       media_type: type,
       size: size,
       image?: image?,
       inline?: image? or type == "text/plain"
     }, digest}
  end

  defp describe_source(_source, _image?), do: :other

  defp media_type(_filename, <<137, "PNG\r\n", 26, "\n", _rest::binary>>), do: "image/png"
  defp media_type(_filename, <<255, 216, 255, _rest::binary>>), do: "image/jpeg"
  defp media_type(_filename, <<"GIF87a", _rest::binary>>), do: "image/gif"
  defp media_type(_filename, <<"GIF89a", _rest::binary>>), do: "image/gif"
  defp media_type(_filename, <<"RIFF", _size::32, "WEBP", _rest::binary>>), do: "image/webp"

  defp media_type(filename, bytes) do
    if String.downcase(Path.extname(filename)) == ".txt" and String.valid?(bytes) and
         not String.contains?(bytes, <<0>>) do
      "text/plain"
    else
      @binary_type
    end
  end
end

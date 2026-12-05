defmodule JidokaWeb.Chat.Attachments do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI
  alias JidokaWeb.Chat.Evidence

  attr :upload, :any, required: true

  def picker(assigns) do
    ~H"""
    <label
      id="chat-attach-files"
      class="jidoka-button jidoka-chat-trigger chat-attach-control"
      data-variant="quiet"
      title="Attach files or images"
    >
      <.icon name="hero-paper-clip" class="size-5" />
      <.live_file_input
        upload={@upload}
        class="chat-attachment-input"
        aria-label="Attach files or images"
      />
    </label>
    """
  end

  attr :upload, :any, required: true

  def pending(assigns) do
    ~H"""
    <UI.Chat.draft_items
      :if={@upload.entries != []}
      id="chat-pending-attachments"
      label="Attachments for this message"
    >
      <:item
        :for={entry <- @upload.entries}
        label={entry.client_name}
        on_remove={JS.push("remove-attachment", value: %{ref: entry.ref})}
      />
    </UI.Chat.draft_items>
    <ul :if={upload_messages(@upload) != []} class="jidoka-field__errors" role="alert">
      <li :for={message <- upload_messages(@upload)}>{message}</li>
    </ul>
    """
  end

  defp upload_messages(upload) do
    entry_errors =
      Enum.flat_map(upload.entries, fn entry ->
        Enum.map(
          upload_errors(upload, entry),
          &"#{entry.client_name}: #{error_message(&1, upload)}"
        )
      end)

    entry_errors ++ Enum.map(upload_errors(upload), &error_message(&1, upload))
  end

  attr :id, :string, required: true
  attr :room_id, :string, required: true
  attr :message_id, :string, required: true
  attr :items, :list, required: true

  attr :jidoka_prefix, :string, default: ""

  def list(assigns) do
    ~H"""
    <div :if={@items != []} id={@id} class="chat-message-attachments">
      <%= for item <- @items do %>
        <% url =
          JidokaWeb.path(
            assigns,
            ~p"/chat/#{@room_id}/messages/#{@message_id}/attachments/#{item.id}"
          ) %>
        <Evidence.attachment
          id={"#{@id}-#{item.id}"}
          name={item.filename}
          description={size_label(item.size)}
          image_src={if(item.image?, do: url)}
        >
          <img :if={item.image?} src={url} alt={item.filename} loading="lazy" />
          <UI.Navigation.link
            href={url}
            target={if(item.inline?, do: "_blank")}
            rel={if(item.inline?, do: "noopener")}
          >
            {if(item.inline?, do: "Open #{item.filename}", else: "Download #{item.filename}")}
          </UI.Navigation.link>
        </Evidence.attachment>
      <% end %>
    </div>
    """
  end

  defp size_label(bytes) when bytes < 1024, do: "#{bytes} B"
  defp size_label(bytes) when bytes < 1024 * 1024, do: "#{Float.round(bytes / 1024, 1)} KiB"
  defp size_label(bytes), do: "#{Float.round(bytes / (1024 * 1024), 1)} MiB"

  defp error_message(:too_many_files, upload), do: "Attach up to #{upload.max_entries} files."

  defp error_message(:too_large, upload),
    do: "Each file must be #{size_label(upload.max_file_size)} or smaller."

  defp error_message(_error, _upload), do: "The file could not be uploaded."
end

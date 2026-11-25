defmodule JidokaWeb.Chat.Attachments do
  @moduledoc false
  use JidokaWeb, :html

  alias JidokaWeb.Chat.Evidence

  attr :upload, :any, required: true

  def picker(assigns) do
    ~H"""
    <label id="chat-attach-files" class="chat-attach-control" title="Attach files or images">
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
    <div :if={@upload.entries != []} id="chat-pending-attachments" class="chat-attachment-chips">
      <div
        :for={entry <- @upload.entries}
        id={"chat-upload-#{entry.ref}"}
        class="chat-attachment-chip"
      >
        <.icon name="hero-paper-clip" class="size-4" />
        <span class="truncate" title={entry.client_name}>{entry.client_name}</span>
        <button
          type="button"
          phx-click="remove-attachment"
          phx-value-ref={entry.ref}
          aria-label={"Remove #{entry.client_name}"}
        >
          <.icon name="hero-x-mark" class="size-4" />
        </button>
        <p :for={error <- upload_errors(@upload, entry)} class="chat-upload-error" role="alert">
          {error_message(error, @upload)}
        </p>
      </div>
    </div>
    <p :for={error <- upload_errors(@upload)} class="chat-upload-error" role="alert">
      {error_message(error, @upload)}
    </p>
    """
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
          <.link
            href={url}
            target={if(item.inline?, do: "_blank")}
            rel={if(item.inline?, do: "noopener")}
            class="chat-thread-link"
          >
            <%= if item.inline? do %>
              <.icon name="hero-arrow-top-right-on-square" class="size-4" /> Open {item.filename}
            <% else %>
              <.icon name="hero-arrow-down-tray" class="size-4" /> Download {item.filename}
            <% end %>
          </.link>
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

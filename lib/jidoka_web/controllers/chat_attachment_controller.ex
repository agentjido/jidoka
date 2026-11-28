defmodule JidokaWeb.ChatAttachmentController do
  @moduledoc false

  use JidokaWeb, :controller

  @doc "Sends a stored attachment to an authorized room member."
  def show(conn, %{"room" => room, "message" => message, "attachment" => attachment}) do
    query = {:attachment, message, attachment}

    case Link.chat({:history, conn.assigns[:jidoka_user], room, query}) do
      {:ok, file} ->
        conn
        |> put_resp_header("cache-control", "private, no-store")
        |> put_resp_header("x-content-type-options", "nosniff")
        |> send_download({:binary, file.bytes},
          filename: file.filename,
          content_type: file.media_type,
          charset: if(file.media_type == "text/plain", do: "utf-8"),
          disposition: if(file.inline?, do: :inline, else: :attachment)
        )

      {:error, :attachment_storage_error} ->
        send_resp(conn, :service_unavailable, "The attachment is unavailable.")

      {:error, _reason} ->
        send_resp(conn, :not_found, "Attachment not found.")
    end
  end
end

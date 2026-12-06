defmodule JidokaAdmin.DiagnosticDownload do
  @moduledoc false
  use Phoenix.Controller, formats: [:html]

  @salt "jidoka admin diagnostic preview"

  @doc "Signs the JSON shown in a diagnostic preview for download."
  def sign(socket, json), do: Phoenix.Token.sign(socket, @salt, json)

  @doc "Returns the signed diagnostic report as a JSON attachment."
  def download(conn, %{"report" => %{"preview" => token}}) when is_binary(token) do
    case Phoenix.Token.verify(conn, @salt, token) do
      {:ok, json} when is_binary(json) ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> send_download({:binary, json}, filename: "jidoka-diagnostics.json")

      _invalid ->
        download(conn, %{})
    end
  end

  def download(conn, _params),
    do: send_resp(conn, :bad_request, "Refresh the diagnostic preview and try again.")
end

defmodule JidokaWeb.IngressController do
  use JidokaWeb, :controller

  alias Jidoka.Onboarding

  @doc false
  def create(conn, %{"agent_id" => agent_id} = params) do
    with :allow <- Onboarding.access(:protected),
         {:ok, token} <- bearer_token(conn),
         :ok <- Jidoka.authenticate_inbox(agent_id, token),
         {:ok, item} <- Jidoka.put_inbox_signal(agent_id, signal_params(params)) do
      {status, result} = if item.duplicate?, do: {:ok, :duplicate}, else: {:accepted, :created}

      conn
      |> put_status(status)
      |> json(%{
        result: result,
        inbox_item: %{
          id: item.id,
          agent_id: item.agent_id,
          signal_id: item.signal_id,
          signal_type: item.signal_type,
          state: item.state,
          received_at: item.received_at
        }
      })
    else
      {:deny, :setup_required} ->
        error(conn, :service_unavailable, "setup_required")

      {:deny, _reason} ->
        error(conn, :forbidden, "access_denied")

      {:error, :missing_inbox_token} ->
        error(conn, :unauthorized, "missing_inbox_token")

      {:error, :invalid_inbox_token} ->
        error(conn, :unauthorized, "invalid_inbox_token")

      {:error, :agent_not_found} ->
        error(conn, :not_found, "agent_not_found")

      {:error, :idempotency_conflict} ->
        error(conn, :conflict, "idempotency_conflict")

      {:error, :agent_storage_error} ->
        error(conn, :service_unavailable, "inbox_unavailable")

      {:error, :inbox_storage_error} ->
        error(conn, :service_unavailable, "inbox_unavailable")

      {:error, _reason} ->
        error(conn, :unprocessable_entity, "invalid_signal")
    end
  end

  defp signal_params(params), do: Map.delete(params, "agent_id")

  defp bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when byte_size(token) > 0 -> {:ok, token}
      _headers -> {:error, :missing_inbox_token}
    end
  end

  defp error(conn, status, code) do
    conn
    |> put_status(status)
    |> json(%{error: %{code: code}})
  end
end

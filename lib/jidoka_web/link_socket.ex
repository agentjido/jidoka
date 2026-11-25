defmodule JidokaWeb.LinkSocket do
  @moduledoc false

  @behaviour Phoenix.Socket.Transport

  @impl true
  def child_spec(_opts), do: :ignore

  @impl true
  def connect(%{connect_info: %{auth_token: token}}) do
    case JidokaLink.authentication({:external_context, token, "link"}) do
      {:ok, context} -> {:ok, context}
      {:error, _reason} -> :error
    end
  end

  def connect(_transport), do: :error

  @impl true
  def init(context) do
    :ok = JidokaLink.watch_credential(context)

    if JidokaLink.credential_active?(context) do
      schedule_expiry(context)
      JidokaLink.open_events(context)
    else
      send(self(), :link_credential_revoked)
      {:ok, context}
    end
  end

  defp schedule_expiry(%{expires_at: expires_at}) do
    remaining = DateTime.diff(expires_at, DateTime.utc_now(), :millisecond)
    Process.send_after(self(), :link_credential_revoked, max(remaining, 0))
  end

  defp schedule_expiry(_context), do: :ok

  @impl true
  def handle_in({frame, opcode: :text}, context) do
    with true <- JidokaLink.credential_active?(context),
         {:ok, reply} <- JidokaLink.handle_json(context, frame),
         true <- JidokaLink.credential_active?(context) do
      {:reply, :ok, {:text, reply}, context}
    else
      _other -> {:stop, :normal, context}
    end
  end

  def handle_in(_frame, context), do: {:stop, :normal, context}

  @impl true
  def handle_info(:link_credential_revoked, context), do: {:stop, :normal, context}

  def handle_info({:jidoka_link_event, _stream, _signal} = message, context) do
    if JidokaLink.credential_active?(context) do
      case JidokaLink.event_json(context, message) do
        {:ok, frame} -> {:push, {:text, frame}, context}
        _other -> {:ok, context}
      end
    else
      {:stop, :normal, context}
    end
  end

  def handle_info(_message, context), do: {:ok, context}

  @impl true
  def terminate(_reason, context) do
    JidokaLink.close_events(context)
    :ok
  end
end

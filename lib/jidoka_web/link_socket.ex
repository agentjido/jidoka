defmodule JidokaWeb.LinkSocket do
  @moduledoc false

  @behaviour Phoenix.Socket.Transport

  @impl true
  def child_spec(_opts), do: :ignore

  @impl true
  def connect(%{connect_info: %{auth_token: token}}) do
    case JidokaLink.authentication({:external_context, token}) do
      {:ok, context} -> {:ok, context}
      {:error, _reason} -> :error
    end
  end

  def connect(_transport), do: :error

  @impl true
  def init(context), do: JidokaLink.open_events(context)

  @impl true
  def handle_in({frame, opcode: :text}, context) do
    case JidokaLink.handle_json(context, frame) do
      {:ok, reply} -> {:reply, :ok, {:text, reply}, context}
      {:error, _reason} -> {:stop, :normal, context}
    end
  end

  def handle_in(_frame, context), do: {:stop, :normal, context}

  @impl true
  def handle_info(message, context) do
    case JidokaLink.event_json(context, message) do
      {:ok, frame} -> {:push, {:text, frame}, context}
      _other -> {:ok, context}
    end
  end

  @impl true
  def terminate(_reason, context) do
    JidokaLink.close_events(context)
    :ok
  end
end

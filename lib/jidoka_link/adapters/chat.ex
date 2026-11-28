defmodule JidokaLink.Adapters.Chat do
  @moduledoc false

  alias Jido.Signal
  alias JidokaLink.Catalog
  alias JidokaLink.Signals.ChatTurnChanged

  @turn_event ChatTurnChanged.type()

  @doc "Sends a chat operation through the configured request function."
  def call(request, operation, data) do
    dispatch(request, "chat.#{operation}", data)
  end

  defp dispatch(request, operation, data) do
    with {:ok, signal} <-
           Catalog.request_signal(operation, data, "/jidoka/link/adapter"),
         {:ok, %Signal{data: %{"status" => "ok", "result" => result}}} <- request.(signal) do
      {:ok, result}
    else
      {:ok, %Signal{data: %{"status" => "error", "error" => %{"code" => code}}}} -> {:error, code}
      _other -> {:error, "link_unavailable"}
    end
  end

  @doc "Runs the callback with a local chat event subscription."
  def with_local_events(context, wait) do
    with {:ok, connection} <- JidokaLink.open_events(context) do
      stream = connection.event_stream

      try do
        wait.(&JidokaLink.handle(connection, &1), stream, stream)
      after
        JidokaLink.close_events(connection)
        discard_events(stream)
      end
    end
  end

  @doc "Gets the outcome of a queued chat Turn."
  def await(events, turn, timeout_ms) do
    events.(turn, fn request, stream, owner ->
      options =
        Map.merge(Map.delete(turn, "agent_id"), %{
          "event" => "chat.turn.changed",
          "target" => turn["agent_id"]
        })

      monitor = Process.monitor(owner)

      try do
        with {:ok, %{"subscription_id" => id}} <-
               dispatch(request, "subscriptions.subscribe", options) do
          try do
            read_or_wait(request, turn, stream, id, monitor, timeout_ms)
          after
            dispatch(request, "subscriptions.unsubscribe", %{"subscription_id" => id})
          end
        end
      after
        Process.demonitor(monitor, [:flush])
      end
    end)
  end

  defp read_or_wait(request, turn, stream, id, monitor, timeout_ms) do
    # Subscribe first so a turn that finishes during the initial read wakes the waiter.
    with {:ok, %{"status" => "pending"}} <- call(request, "turn", turn) do
      receive do
        {:jidoka_link_event, ^stream,
         %Signal{type: @turn_event, data: %{"subscription_id" => ^id}}} ->
          read_terminal(request, turn)

        {:DOWN, ^monitor, :process, _owner, _reason} ->
          {:error, "link_unavailable"}
      after
        timeout_ms -> read_terminal(request, turn)
      end
    end
  end

  defp read_terminal(request, turn) do
    case call(request, "turn", turn) do
      {:ok, %{"status" => "pending"}} -> {:error, "turn_timeout"}
      result -> result
    end
  end

  defp discard_events(stream) do
    receive do
      {:jidoka_link_event, ^stream, _event} -> discard_events(stream)
    after
      0 -> :ok
    end
  end
end

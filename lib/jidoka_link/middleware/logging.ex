defmodule JidokaLink.Middleware.Logging do
  @moduledoc false

  @behaviour JidokaLink.Middleware

  alias Jido.Signal
  alias JidokaLink.Catalog

  require Logger

  @impl true
  def call(direction, %Signal{} = signal) do
    Logger.debug(fn ->
      "JidokaLink #{direction} #{details(direction, signal)} id=#{text(signal.id)}"
    end)

    signal
  end

  defp details(:inbound, signal) do
    "operation=#{Catalog.operation_id(signal) || "unknown"}"
  end

  defp details(:outbound, %Signal{type: type, extensions: %{"linkreplyto" => request_id}}) do
    "type=#{text(type)} reply_to=#{text(request_id)}"
  end

  defp details(:outbound, %Signal{type: type}), do: "type=#{text(type)}"

  defp text(value) when is_binary(value) and byte_size(value) <= 128, do: inspect(value)
  defp text(_value), do: "-"
end

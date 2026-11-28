defmodule JidokaLink.Middleware do
  @moduledoc false

  alias Jido.Signal

  @type direction :: :inbound | :outbound
  @callback call(direction(), Signal.t()) :: Signal.t()

  @doc "Runs the configured middleware for a Link request."
  def run(direction, %Signal{} = signal) do
    :jidoka
    |> Application.fetch_env!(:link_middleware)
    |> Enum.reduce(signal, fn middleware, signal -> middleware.call(direction, signal) end)
  end
end

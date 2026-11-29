defmodule Jidoka.Jido do
  use Boundary, deps: [Jidoka.Storage]

  @moduledoc "The single Jido runtime instance owned by Jidoka."

  @namespace "jidoka/runtime/v1"
  @persistence Jidoka.Storage.checkpoint_adapter()

  use Jido,
    otp_app: :jidoka,
    namespace: @namespace,
    persistence: @persistence

  @doc false
  def runtime_configuration do
    config = config()

    %{
      namespace: Keyword.get(config, :namespace, @namespace),
      persistence: Keyword.get(config, :persistence, @persistence)
    }
  end
end

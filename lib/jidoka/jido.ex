defmodule Jidoka.Jido do
  use Boundary, deps: [Jidoka.Storage]

  @moduledoc "The single Jido runtime instance owned by Jidoka."

  use Jido,
    otp_app: :jidoka,
    namespace: "jidoka/primary",
    persistence: Jidoka.Storage.Checkpoints.adapter()
end

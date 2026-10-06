defmodule Jidoka.Jido do
  @moduledoc "The single Jido runtime instance owned by Jidoka."

  use Jido,
    otp_app: :jidoka,
    namespace: "jidoka/primary",
    persistence: {Jido.Persistence.Ecto, repo: Jidoka.Data.repo()}
end

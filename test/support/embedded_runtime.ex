defmodule JidokaTest.EmbeddedRuntime do
  @moduledoc false
  use Jidoka, otp_app: :fixture_host

  @impl Jidoka
  def agents do
    [
      {"embedded-maintainer", JidokaTest.Agents.ActionSessionAgent},
      {"embedded-scout", JidokaTest.Agents.AISessionAgent}
    ]
  end
end

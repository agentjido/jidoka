defmodule JidokaTest.Agents.ActionSessionAgent do
  @moduledoc false

  use Jido.Agent,
    name: "action_session",
    description: "Replies to Session messages with a deterministic Action."

  alias JidokaTest.Actions.SessionReply

  routes do
    signal_source "/fixture/action-session"

    route "fixture.session.request", SessionReply do
      state(:unchanged)
      reply("fixture.session.response", from: output())
    end
  end
end

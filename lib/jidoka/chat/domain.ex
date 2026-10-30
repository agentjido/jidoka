defmodule Jidoka.Chat.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Chat.Room)
    resource(Jidoka.Chat.RoomMessage)
    resource(Jidoka.Chat.AgentBinding)
  end
end

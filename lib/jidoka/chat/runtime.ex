defmodule Jidoka.Chat.Runtime do
  @moduledoc "Jido Chat Runtime bound to Jidoka's Jido instance and Ash storage."

  use Jido.Chat.Runtime,
    jido: Jidoka.Jido,
    storage: {Jidoka.Chat.Storage, Jidoka.Chat.Domain}
end

defmodule Jidoka.Chat.LocalRoom do
  @moduledoc false

  use Jido.Chat.Runtime.Room, name: "jidoka_chat_room"

  room do
    admin("human")
    history_limit(200)
    member_limit(50)
  end
end

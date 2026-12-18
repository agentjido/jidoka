defmodule Jidoka.Chat.NativeRoom do
  @moduledoc false

  import Jidoka.Chat.NativeConfig, only: [room_runtime: 1]

  use Jido.Chat.Runtime.Room, name: "jidoka_conversation"

  room do
    runtime(room_runtime(Jidoka.Chat.NativeRuntime))
    authorizer(Jido.Chat.Authorizer.DenyAll)
    member_limit(50)
    history_limit(20)
  end
end

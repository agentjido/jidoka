defmodule Jidoka.Chat.NativeRoom do
  @moduledoc false

  use Jido.Chat.Runtime.Room, name: "jidoka_conversation"

  room do
    runtime(Jidoka.Chat.NativeRuntime)
    authorizer(Jido.Chat.Authorizer.DenyAll)
    member_limit(50)
    history_limit(20)
  end
end

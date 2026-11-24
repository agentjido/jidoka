defmodule Jidoka.Chat.NativeRuntime do
  @moduledoc false

  use Jido.Chat.Runtime,
    jido: Jidoka.Jido,
    storage: {Jidoka.Chat.NativeStorage, Jidoka.Chat.Domain},
    room_agent_options: [partition: "chat", persistence: false],
    room_definitions: %{"jidoka/conversation" => Jidoka.Chat.NativeRoom}
end

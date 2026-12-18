defmodule Jidoka.Chat.NativeRuntime do
  @moduledoc false

  import Jidoka.Chat.NativeConfig, only: [runtime_options: 1]

  use Jido.Chat.Runtime,
      runtime_options(
        jido: Jidoka.Jido,
        storage: {Jidoka.Chat.NativeStorage, Jidoka.Chat.Domain},
        room_agent_options: [partition: "chat", persistence: false],
        room_definitions: %{"jidoka/conversation" => Jidoka.Chat.NativeRoom}
      )
end

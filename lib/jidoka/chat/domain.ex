defmodule Jidoka.Chat.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Chat.Room
    resource Jidoka.Chat.RoomMessage
    resource Jidoka.Chat.MessageMention
    resource Jidoka.Chat.AgentBinding
    resource Jidoka.Chat.RoomSettings
    resource Jidoka.Chat.Membership
    resource Jidoka.Chat.Summary
    resource Jidoka.Chat.ReplyWork
  end
end

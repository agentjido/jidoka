defmodule Jidoka.Inboxes.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Inboxes.Inbox)
    resource(Jidoka.Inboxes.Item)
    resource(Jidoka.Inboxes.Credential)
    resource(Jidoka.Inboxes.LifecycleEntry)
  end
end

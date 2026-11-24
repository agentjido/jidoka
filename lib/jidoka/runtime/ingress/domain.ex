defmodule Jidoka.Runtime.Ingress.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Runtime.Ingress.Inbox
    resource Jidoka.Runtime.Ingress.Item
    resource Jidoka.Runtime.Ingress.Credential
    resource Jidoka.Runtime.Ingress.LifecycleEntry
  end
end

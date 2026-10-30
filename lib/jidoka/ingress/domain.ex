defmodule Jidoka.Ingress.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Ingress.Inbox)
    resource(Jidoka.Ingress.Item)
    resource(Jidoka.Ingress.Credential)
    resource(Jidoka.Ingress.LifecycleEntry)
  end
end

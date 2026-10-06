defmodule Jidoka.Actors.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Actors.Actor)
    resource(Jidoka.Actors.ActorEvent)
  end
end

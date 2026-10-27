defmodule Jidoka.Sessions.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Sessions.Session)
    resource(Jidoka.Sessions.Message)
  end
end

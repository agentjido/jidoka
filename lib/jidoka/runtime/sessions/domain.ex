defmodule Jidoka.Runtime.Sessions.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Runtime.Sessions.Session
    resource Jidoka.Runtime.Sessions.Message
    resource Jidoka.Runtime.Sessions.SessionRequest
  end
end

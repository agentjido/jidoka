defmodule Jidoka.Accounts.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Accounts.User)
    resource(Jidoka.Accounts.Token)
  end
end

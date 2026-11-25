defmodule Jidoka.Accounts.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Accounts.User
    resource Jidoka.Accounts.Token
    resource Jidoka.Accounts.IdentityBinding
    resource Jidoka.Accounts.LinkCredential
  end
end

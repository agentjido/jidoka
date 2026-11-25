defmodule Jidoka.Storage.Credentials.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Storage.Credentials.Credential
  end
end

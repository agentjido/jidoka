defmodule Jidoka.Storage.Credentials.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Storage.Credentials.Credential)
  end
end

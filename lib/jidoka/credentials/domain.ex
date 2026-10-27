defmodule Jidoka.Credentials.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Credentials.ProviderCredential)
  end
end

defmodule Jidoka.Inference.Credentials.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Inference.Credentials.ProviderCredential)
  end
end

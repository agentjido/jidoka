defmodule Jidoka.Inference.Credentials.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Inference.Credentials.ProviderCredential
  end
end

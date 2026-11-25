defmodule Jidoka.Inference.Usage.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Inference.Usage.Request
  end
end

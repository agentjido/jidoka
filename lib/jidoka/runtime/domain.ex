defmodule Jidoka.Runtime.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Runtime.Work
  end
end

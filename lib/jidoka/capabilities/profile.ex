defmodule Jidoka.Capabilities.Profile do
  @moduledoc "A named capability selection that expands into library references."

  @type capability_reference :: String.t() | %{required(String.t()) => term()}

  @callback id() :: String.t()
  @callback vsn() :: pos_integer()
  @callback name() :: String.t()
  @callback description() :: String.t()
  @callback capabilities() :: [capability_reference()]
end

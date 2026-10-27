defmodule Jidoka.Authentication.Profile do
  @moduledoc false

  @callback name() :: :desktop | :hosted
  @callback strategy() :: atom()
  @callback auth_routes_prefix() :: String.t()
  @callback sign_in_path() :: String.t()
  @callback register_path() :: String.t()
  @callback sign_out_path() :: String.t()
end

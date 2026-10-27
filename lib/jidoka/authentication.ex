defmodule Jidoka.Authentication do
  @moduledoc "Compile-selected authentication profile for Desktop or hosted Jidoka."

  @profile Application.compile_env!(:jidoka, :authentication).profile
  @profiles %{
    desktop: Jidoka.Authentication.Desktop,
    hosted: Jidoka.Authentication.Hosted
  }
  @profile_module Map.fetch!(@profiles, @profile)

  @spec profile() :: :desktop | :hosted
  def profile, do: @profile_module.name()

  @spec profile_module() :: module()
  def profile_module, do: @profile_module

  @spec strategy() :: atom()
  def strategy, do: @profile_module.strategy()

  @spec auth_routes_prefix() :: String.t()
  def auth_routes_prefix, do: @profile_module.auth_routes_prefix()

  @spec sign_in_path() :: String.t()
  def sign_in_path, do: @profile_module.sign_in_path()

  @spec register_path() :: String.t()
  def register_path, do: @profile_module.register_path()

  @spec sign_out_path() :: String.t()
  def sign_out_path, do: @profile_module.sign_out_path()
end

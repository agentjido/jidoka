defmodule Jidoka.Authentication do
  use Boundary,
    deps: [Jidoka.Vault],
    exports: [TokenSigningSecret]

  @moduledoc "Compile-selected authentication profile for Desktop or hosted Jidoka."

  @profile Application.compile_env!(:jidoka, :authentication).profile
  @profiles %{
    desktop: %{
      strategy: :desktop_password,
      auth_routes_prefix: "/auth",
      sign_in_path: "/sign-in",
      register_path: "/register",
      sign_out_path: "/sign-out"
    },
    hosted: %{
      strategy: :hosted_password,
      auth_routes_prefix: "/auth",
      sign_in_path: "/sign-in",
      register_path: "/register",
      sign_out_path: "/sign-out"
    }
  }
  @config Map.fetch!(@profiles, @profile)

  @spec profile() :: :desktop | :hosted
  def profile, do: @profile

  @spec strategy() :: atom()
  def strategy, do: @config.strategy

  @spec auth_routes_prefix() :: String.t()
  def auth_routes_prefix, do: @config.auth_routes_prefix

  @spec sign_in_path() :: String.t()
  def sign_in_path, do: @config.sign_in_path

  @spec register_path() :: String.t()
  def register_path, do: @config.register_path

  @spec sign_out_path() :: String.t()
  def sign_out_path, do: @config.sign_out_path
end

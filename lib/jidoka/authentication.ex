defmodule Jidoka.Authentication do
  use Boundary,
    deps: [Jidoka.Vault],
    exports: [ProviderSecret, TokenSigningSecret]

  @moduledoc "Compile-selected authentication capabilities for Desktop or hosted Jidoka."

  @profile Application.compile_env(:jidoka, [:authentication, :profile], :hosted)
  @profiles %{
    desktop: %{
      strategy: :desktop_password,
      local_device_authentication?: true,
      password_registration?: false
    },
    hosted: %{
      strategy: :hosted_password,
      local_device_authentication?: false,
      password_registration?: true
    }
  }
  @config Map.fetch!(@profiles, @profile)
  @auth_routes_prefix "/auth"
  @sign_in_path "/sign-in"
  @register_path "/register"
  @sign_out_path "/sign-out"

  @type profile :: :desktop | :hosted
  @type strategy :: :desktop_password | :hosted_password

  @doc "Returns the authentication profile for this build."
  @spec profile() :: profile()
  def profile, do: @profile

  @doc "Returns the Ash Authentication strategy for this build."
  @spec strategy() :: strategy()
  def strategy, do: @config.strategy

  @doc "Returns true when this build uses trusted local-device authentication."
  @spec local_device_authentication?() :: boolean()
  def local_device_authentication?, do: @config.local_device_authentication?

  @doc "Returns true when this build exposes password registration."
  @spec password_registration?() :: boolean()
  def password_registration?, do: @config.password_registration?

  @doc "Returns the route prefix for Ash Authentication callbacks."
  @spec auth_routes_prefix() :: String.t()
  def auth_routes_prefix, do: @auth_routes_prefix

  @doc "Returns the public sign-in path."
  @spec sign_in_path() :: String.t()
  def sign_in_path, do: @sign_in_path

  @doc "Returns the public registration path."
  @spec register_path() :: String.t()
  def register_path, do: @register_path

  @doc "Returns the public sign-out path."
  @spec sign_out_path() :: String.t()
  def sign_out_path, do: @sign_out_path
end

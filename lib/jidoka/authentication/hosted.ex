defmodule Jidoka.Authentication.Hosted do
  @moduledoc "Authentication profile for the hosted Server artifact."

  @behaviour Jidoka.Authentication.Profile

  @impl true
  def name, do: :hosted

  @impl true
  def strategy, do: :hosted_password

  @impl true
  def auth_routes_prefix, do: "/hosted/auth"

  @impl true
  def sign_in_path, do: "/hosted/sign-in"

  @impl true
  def register_path, do: "/hosted/register"

  @impl true
  def sign_out_path, do: "/hosted/sign-out"
end

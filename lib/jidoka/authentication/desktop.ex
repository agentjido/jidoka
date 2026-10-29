defmodule Jidoka.Authentication.Desktop do
  @moduledoc "Authentication profile for the local Desktop artifact."

  @behaviour Jidoka.Authentication.Profile

  @impl true
  def name, do: :desktop

  @impl true
  def strategy, do: :desktop_password

  @impl true
  def auth_routes_prefix, do: "/auth"

  @impl true
  def sign_in_path, do: "/sign-in"

  @impl true
  def register_path, do: "/register"

  @impl true
  def sign_out_path, do: "/sign-out"
end

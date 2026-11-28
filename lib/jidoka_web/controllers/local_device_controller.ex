defmodule JidokaWeb.LocalDeviceController do
  @moduledoc false

  use JidokaWeb, :controller

  alias JidokaLink.BrowserAuth

  @doc "Claims the local owner and starts the owner session."
  def claim(conn, %{"owner" => %{"name" => name, "email" => email}}) do
    case BrowserAuth.claim_local_owner(conn, name, email) do
      {:ok, owner} -> JidokaWeb.AuthController.success(conn, {:local_device, :claim}, owner, nil)
      {:error, reason} -> claim_failure(conn, reason)
    end
  end

  def claim(conn, _params), do: claim_failure(conn, :invalid_owner)

  @doc "Starts a session for the local device owner."
  def sign_in(conn, _params) do
    case BrowserAuth.sign_in_local_owner(conn) do
      {:ok, owner} when not is_nil(owner) ->
        JidokaWeb.AuthController.success(conn, {:local_device, :sign_in}, owner, nil)

      {:ok, nil} ->
        conn
        |> put_flash(:error, "Finish local setup before you sign in.")
        |> redirect(to: JidokaWeb.path(conn, ~p"/"))

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Jidoka could not start the local session.")
        |> redirect(to: JidokaWeb.path(conn, Link.authentication(:sign_in_path)))
    end
  end

  defp claim_failure(conn, reason) do
    message =
      case reason do
        :invalid_owner_name -> "Enter your name."
        :invalid_owner_email -> "Enter a valid email address."
        :invalid_owner -> "Enter your name and email address."
        :local_device_required -> "Local owner setup is available only on this device."
        :owner_exists -> "The local owner already exists."
        _reason -> "Jidoka could not create the local owner."
      end

    conn
    |> put_flash(:error, message)
    |> redirect(to: JidokaWeb.path(conn, ~p"/"))
  end
end

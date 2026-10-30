defmodule JidokaWeb.LocalDeviceController do
  @moduledoc false

  use JidokaWeb, :controller

  alias Jidoka.Accounts.User

  def claim(conn, %{"owner" => %{"name" => name, "email" => email}}) do
    with :ok <- require_local_device(conn),
         {:ok, %{owner: %User{} = owner}} <- Jidoka.Onboarding.claim_local_owner(name, email),
         {:ok, owner} <- put_session_token(owner) do
      JidokaWeb.AuthController.success(conn, {:local_device, :claim}, owner, nil)
    else
      {:error, reason} -> claim_failure(conn, reason)
    end
  end

  def claim(conn, _params), do: claim_failure(conn, :invalid_owner)

  def sign_in(conn, _params) do
    with :ok <- require_local_device(conn),
         {:ok, %User{} = owner} <- Jidoka.Accounts.owner(),
         {:ok, owner} <- put_session_token(owner) do
      JidokaWeb.AuthController.success(conn, {:local_device, :sign_in}, owner, nil)
    else
      {:ok, nil} ->
        conn
        |> put_flash(:error, "Finish local setup before you sign in.")
        |> redirect(to: ~p"/")

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Jidoka could not start the local session.")
        |> redirect(to: Jidoka.Authentication.sign_in_path())
    end
  end

  defp require_local_device(conn) do
    with true <- local_device_profile?(),
         true <- loopback?(conn.remote_ip) do
      :ok
    else
      false -> {:error, :local_device_required}
    end
  end

  defp local_device_profile? do
    :jidoka
    |> Application.fetch_env!(:authentication)
    |> Map.fetch!(:profile)
    |> Kernel.==(:desktop)
  end

  defp loopback?({127, _b, _c, _d}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?(_remote_ip), do: false

  defp put_session_token(owner) do
    case AshAuthentication.Jwt.token_for_user(owner) do
      {:ok, token, _claims} -> {:ok, Ash.Resource.put_metadata(owner, :token, token)}
      :error -> {:error, :session_token_failed}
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
    |> redirect(to: ~p"/")
  end
end

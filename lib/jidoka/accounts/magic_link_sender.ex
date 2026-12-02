defmodule Jidoka.Accounts.MagicLinkSender do
  @moduledoc false
  @behaviour AshAuthentication.Sender

  import Swoosh.Email
  require Logger

  @impl true
  def send(user, token, _opts) do
    with origin when is_binary(origin) <- Application.get_env(:jidoka, :auth_origin),
         {:ok, _receipt} <- deliver(user, token, origin) do
      :ok
    else
      _other ->
        Logger.warning("Jidoka could not deliver the owner sign-in email")
        :ok
    end
  end

  @doc "Builds the sign-in address for a magic link token."
  def url(token, origin) do
    String.trim_trailing(origin, "/") <>
      "/auth/user/magic_link?" <> URI.encode_query(%{"token" => token})
  end

  defp deliver(user, token, origin) do
    new()
    |> from({"Jidoka", Application.fetch_env!(:jidoka, :auth_mail_from)})
    |> to(to_string(user.email))
    |> subject("Sign in to Jidoka")
    |> text_body(
      "Open this link and confirm sign-in. The link expires in 10 minutes.\n\n" <>
        url(token, origin)
    )
    |> Jidoka.Mailer.deliver()
  end
end

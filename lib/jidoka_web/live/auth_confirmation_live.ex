defmodule JidokaWeb.AuthConfirmationLive do
  @moduledoc false

  # Confirms a magic sign-in link or a sign-out with a POST or DELETE form.
  use JidokaWeb, :live_view

  alias Jidoka.UI

  @impl true
  def mount(params, session, socket) do
    {:ok,
     socket
     |> assign_new(:jidoka_prefix, fn -> Map.get(session, "jidoka_prefix", "") end)
     |> assign_new(:current_scope, fn -> nil end)
     |> assign(:form, to_form(%{}, as: :user))
     |> assign(:token, params["token"])
     |> assign(:sign_out_path, session["sign_out_path"])}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      jidoka_prefix={@jidoka_prefix}
      flash={@flash}
      current_scope={@current_scope}
      authentication
    >
      <UI.Auth.screen
        id="auth"
        title={if(@live_action == :sign_out, do: "Sign out", else: "Sign in")}
        description={description(@live_action)}
      >
        <:brand>
          <Layouts.brand_mark />
          <strong>Jidoka</strong>
        </:brand>
        <UI.Auth.confirmation_form
          :if={@live_action == :magic_link}
          id="magic-link-confirm"
          form={@form}
          mode={:magic_link}
          action={JidokaWeb.path(assigns, "/auth/user/magic_link")}
          token={@token}
          submit="Sign in to Jidoka"
        />
        <UI.Auth.confirmation_form
          :if={@live_action == :sign_out}
          id="sign-out-confirm"
          mode={:sign_out}
          action={@sign_out_path}
        />
      </UI.Auth.screen>
    </Layouts.app>
    """
  end

  defp description(:sign_out), do: "End this Jidoka session?"
  defp description(:magic_link), do: "Continue with the sign-in link from your email."
end

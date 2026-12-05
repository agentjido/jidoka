defmodule JidokaWeb.SignInLive do
  @moduledoc false

  use JidokaWeb, :live_view

  alias Jidoka.UI
  alias JidokaLink.BrowserAuth

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       form: to_form(%{}, as: :user),
       password_form: BrowserAuth.password_form(socket.assigns.live_action),
       local_device?: Link.authentication(:local_device?),
       magic_link?: socket.assigns.jidoka_prefix == "" and BrowserAuth.magic_link_enabled?(),
       password_registration?: not BrowserAuth.owner_email_configured?(),
       providers: if(socket.assigns.jidoka_prefix == "", do: BrowserAuth.providers(), else: []),
       development_owner: development_owner()
     )}
  end

  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      jidoka_prefix={@jidoka_prefix}
      flash={@flash}
      current_scope={@current_scope}
      authentication
    >
      <div class="jidoka-auth-appearance">
        <Layouts.theme_toggle />
      </div>

      <UI.Auth.screen
        id="auth"
        title={if(@live_action == :register, do: "Create the owner account", else: "Sign in")}
      >
        <:brand>
          <Layouts.brand_mark />
          <strong>Jidoka</strong>
        </:brand>

        <UI.Auth.action_form
          :if={@local_device?}
          id="local-device-sign-in"
          action={JidokaWeb.path(assigns, ~p"/auth/local-device/sign-in")}
          submit="Continue on this device"
        >
          <p>This Jidoka trusts access from this local device.</p>
        </UI.Auth.action_form>

        <UI.Auth.request_form
          :if={@magic_link? && @live_action == :sign_in}
          id="magic-link-auth"
          form={@form}
          action={JidokaWeb.path(assigns, "/auth/user/magic_link/request")}
          identity_label="Email"
          submit="Send a sign-in link"
        />

        <UI.Navigation.link
          :if={Phoenix.Flash.get(@flash, :sign_in_link)}
          id="local-sign-in-link"
          href={Phoenix.Flash.get(@flash, :sign_in_link)}
          variant="primary"
        >
          Open sign-in link
        </UI.Navigation.link>

        <UI.Auth.providers :if={@live_action == :sign_in && @providers != []}>
          <:provider :for={provider <- @providers} href={"/auth/user/" <> provider}>
            Sign in with {provider_name(provider)}
          </:provider>
        </UI.Auth.providers>

        <UI.Auth.password_form
          :if={!@local_device?}
          id="password-auth"
          form={@form}
          mode={if(@live_action == :register, do: :register, else: :sign_in)}
          action={JidokaWeb.path(assigns, @password_form.path)}
          identity_label="Email"
          confirmation?={@password_form.confirmation?}
          submit={if(@live_action == :register, do: "Continue", else: "Sign in")}
        />

        <:footer :if={!@local_device?}>
          <UI.Navigation.link
            :if={@live_action == :register}
            href={JidokaWeb.path(assigns, Link.authentication(:sign_in_path))}
            variant="quiet"
          >
            Sign in instead
          </UI.Navigation.link>
          <UI.Navigation.link
            :if={@live_action == :sign_in && @password_registration?}
            href={JidokaWeb.path(assigns, Link.authentication(:register_path))}
            variant="quiet"
          >
            Create an account
          </UI.Navigation.link>
        </:footer>

        <:aside :if={!@local_device? && @live_action == :sign_in && @development_owner}>
          <section id="development-sign-in" aria-label="Local development sign-in">
            <p>Local development account</p>
            <UI.Data.facts>
              <:item label="Email">{@development_owner.email}</:item>
              <:item label="Password">{@development_owner.password}</:item>
            </UI.Data.facts>
          </section>
        </:aside>
      </UI.Auth.screen>
    </Layouts.app>
    """
  end

  defp development_owner do
    case Application.get_env(:jidoka, :development_owner_seed) do
      config when is_list(config) ->
        with email when is_binary(email) <- Keyword.get(config, :email),
             password when is_binary(password) <- Keyword.get(config, :password) do
          %{email: email, password: password}
        else
          _invalid -> nil
        end

      _not_configured ->
        nil
    end
  end

  defp provider_name("github"), do: "GitHub"
  defp provider_name("google"), do: "Google"
end

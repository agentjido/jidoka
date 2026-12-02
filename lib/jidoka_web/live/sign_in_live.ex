defmodule JidokaWeb.SignInLive do
  @moduledoc false

  use JidokaWeb, :live_view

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

      <header class="jidoka-auth-intro" aria-labelledby="auth-title">
        <Layouts.brand_mark />
        <div>
          <strong>Jidoka</strong>
          <h1 id="auth-title" class="jidoka-auth-title">
            {if(@live_action == :register, do: "Create the owner account", else: "Sign in")}
          </h1>
        </div>
      </header>

      <form
        :if={@local_device?}
        id="local-device-sign-in"
        action={JidokaWeb.path(assigns, ~p"/auth/local-device/sign-in")}
        method="post"
        class="jidoka-auth-panel jidoka-auth-form"
      >
        <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
        <p>This Jidoka trusts access from this local device.</p>
        <button type="submit" class="jidoka-auth-submit">Continue on this device</button>
      </form>

      <.form
        :if={@magic_link? && @live_action == :sign_in}
        for={@form}
        id="magic-link-auth"
        action={JidokaWeb.path(assigns, "/auth/user/magic_link/request")}
        method="post"
        class="jidoka-auth-panel jidoka-auth-form"
      >
        <.input field={@form[:email]} type="email" label="Email" autocomplete="email" required />
        <button type="submit" class="jidoka-auth-submit">Send a sign-in link</button>
      </.form>

      <a
        :if={Phoenix.Flash.get(@flash, :sign_in_link)}
        id="local-sign-in-link"
        href={Phoenix.Flash.get(@flash, :sign_in_link)}
        class="jidoka-auth-submit"
      >
        Open sign-in link
      </a>

      <nav :if={@live_action == :sign_in && @providers != []} class="jidoka-auth-links">
        <.link :for={provider <- @providers} href={"/auth/user/" <> provider} class="jidoka-auth-link">
          Sign in with {provider_name(provider)}
        </.link>
      </nav>

      <div :if={!@local_device?} class="jidoka-auth-shell">
        <div class="jidoka-auth-panel">
          <.form
            for={@form}
            id="password-auth"
            action={JidokaWeb.path(assigns, @password_form.path)}
            method="post"
            class="jidoka-auth-form"
          >
            <.input
              field={@form[:email]}
              type="email"
              label="Email"
              autocomplete="username"
              class="jidoka-auth-input"
              required
            />
            <.input
              field={@form[:password]}
              type="password"
              label="Password"
              autocomplete={
                if(@live_action == :register, do: "new-password", else: "current-password")
              }
              class="jidoka-auth-input"
              required
            />
            <.input
              :if={@password_form.confirmation?}
              field={@form[:password_confirmation]}
              type="password"
              label="Confirm password"
              autocomplete="new-password"
              class="jidoka-auth-input"
              required
            />
            <button type="submit" class="jidoka-auth-submit">
              {if(@live_action == :register, do: "Continue", else: "Sign in")}
            </button>
          </.form>
          <nav class="jidoka-auth-links">
            <.link
              :if={@live_action == :register}
              href={JidokaWeb.path(assigns, Link.authentication(:sign_in_path))}
              class="jidoka-auth-link"
            >
              Sign in instead
            </.link>
            <.link
              :if={@live_action == :sign_in && @password_registration?}
              href={JidokaWeb.path(assigns, Link.authentication(:register_path))}
              class="jidoka-auth-link"
            >
              Create an account
            </.link>
          </nav>
        </div>
      </div>

      <aside
        :if={!@local_device? && @live_action == :sign_in && @development_owner}
        id="development-sign-in"
        class="jidoka-auth-development"
        aria-label="Local development sign-in"
      >
        <p>Local development account</p>
        <dl>
          <dt>Email</dt>
          <dd>{@development_owner.email}</dd>
          <dt>Password</dt>
          <dd>{@development_owner.password}</dd>
        </dl>
      </aside>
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

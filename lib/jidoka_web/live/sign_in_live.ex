defmodule JidokaWeb.SignInLive do
  @moduledoc false

  use AshAuthentication.Phoenix.Overrides.Overridable,
    root_class: "CSS class for the root `div` element.",
    sign_in_id: "Element ID for the `SignIn` LiveComponent."

  use AshAuthentication.Phoenix.Web, :live_view

  alias AshAuthentication.Phoenix.Components
  alias JidokaWeb.Layouts

  @impl true
  def mount(_params, session, socket) do
    overrides =
      Map.get(session, "overrides", [AshAuthentication.Phoenix.Overrides.Default])

    socket =
      socket
      |> assign(overrides: overrides)
      |> assign_new(:otp_app, fn -> nil end)
      |> assign(:path, session["path"] || "/")
      |> assign(:reset_path, session["reset_path"])
      |> assign(:register_path, session["register_path"])
      |> assign(:current_tenant, session["tenant"])
      |> assign(:resources, session["resources"])
      |> assign(:context, session["context"] || %{})
      |> assign(:auth_routes_prefix, session["auth_routes_prefix"])
      |> assign(:gettext_fn, session["gettext_fn"])
      |> assign(:local_device?, local_device_profile?())
      |> assign(:development_owner, development_owner())

    {:ok, socket}
  end

  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div class={override_for(@overrides, :root_class)}>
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
        action="/auth/local-device/sign-in"
        method="post"
        class="jidoka-auth-panel jidoka-auth-form"
      >
        <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
        <p>This Jidoka trusts access from this local device.</p>
        <button type="submit" class="jidoka-auth-submit">Continue on this device</button>
      </form>

      <.live_component
        :if={!@local_device?}
        module={Components.SignIn}
        otp_app={@otp_app}
        live_action={@live_action}
        path={@path}
        auth_routes_prefix={@auth_routes_prefix}
        resources={@resources}
        reset_path={@reset_path}
        register_path={@register_path}
        id={override_for(@overrides, :sign_in_id, "sign-in")}
        overrides={@overrides}
        current_tenant={@current_tenant}
        context={@context}
        gettext_fn={@gettext_fn}
      />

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
    </div>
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

  defp local_device_profile? do
    :jidoka
    |> Application.fetch_env!(:authentication)
    |> Map.fetch!(:profile)
    |> Kernel.==(:desktop)
  end
end

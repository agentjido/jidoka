defmodule JidokaWeb.AuthOverrides do
  @moduledoc false

  use AshAuthentication.Phoenix.Overrides

  alias AshAuthentication.Phoenix.{Components, SignInLive}

  override SignInLive do
    set :root_class, "min-h-screen bg-base-200 px-4 py-10 sm:py-16"
  end

  override Components.SignIn do
    set :root_class, "mx-auto flex w-full max-w-md flex-col justify-center"
    set :strategy_class, "rounded-2xl border border-base-300 bg-base-100 p-6 shadow-sm sm:p-8"

    set :authentication_error_container_class,
        "mb-4 rounded-lg bg-error/10 p-3 text-sm text-error"

    set :authentication_error_text_class, nil
    set :strategy_display_order, :forms_first
  end

  override Components.Banner do
    set :root_class, "mb-6 flex justify-center"
    set :href_url, nil
    set :image_url, nil
    set :dark_image_url, nil
    set :text, "Jidoka"
    set :text_class, "text-lg font-semibold tracking-tight text-base-content"
  end

  override Components.Password do
    set :root_class, nil
    set :interstitial_class, "mt-4 flex justify-between gap-3 text-sm"
    set :toggler_class, "text-primary transition hover:opacity-75"
    set :sign_in_toggle_text, "Sign in instead"
    set :register_toggle_text, "Create an account"
    set :reset_toggle_text, "Forgot password?"
  end

  override Components.Password.RegisterForm do
    set :label_class, "mb-5 text-2xl font-semibold tracking-tight text-base-content"
    set :button_text, "Continue"
    set :disable_button_text, "Creating account…"
  end

  override Components.Password.SignInForm do
    set :label_class, "mb-5 text-2xl font-semibold tracking-tight text-base-content"
  end
end

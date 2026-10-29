defmodule JidokaWeb.AuthOverrides do
  @moduledoc false

  use AshAuthentication.Phoenix.Overrides

  alias AshAuthentication.Phoenix.{Components, SignOutLive}
  alias JidokaWeb.SignInLive

  override SignInLive do
    set :root_class, "jidoka-auth-page"
  end

  override SignOutLive do
    set :root_class, "jidoka-auth-page"
  end

  override Components.SignIn do
    set :root_class, "jidoka-auth-shell"
    set :strategy_class, "jidoka-auth-panel"
    set :authentication_error_container_class, "jidoka-auth-error"

    set :authentication_error_text_class, nil
    set :strategy_display_order, :forms_first
  end

  override Components.Banner do
    set :root_class, "hidden"
    set :href_url, nil
    set :image_url, nil
    set :dark_image_url, nil
    set :text, "Jidoka"
    set :text_class, "jidoka-auth-banner-text"
  end

  override Components.Password do
    set :root_class, "jidoka-auth-strategy"
    set :interstitial_class, "jidoka-auth-links"
    set :toggler_class, "jidoka-auth-link"
    set :hide_class, "hidden"
    set :sign_in_toggle_text, "Sign in instead"
    set :register_toggle_text, "Create an account"
    set :reset_toggle_text, "Forgot password?"
  end

  override Components.Password.RegisterForm do
    set :root_class, nil
    set :label_class, "jidoka-auth-heading"
    set :form_class, "jidoka-auth-form"
    set :slot_class, nil
    set :button_text, "Continue"
    set :disable_button_text, "Creating account…"
  end

  override Components.Password.SignInForm do
    set :root_class, nil
    set :label_class, "jidoka-auth-heading"
    set :form_class, "jidoka-auth-form"
    set :slot_class, nil
    set :button_text, "Sign in"
    set :disable_button_text, "Signing in…"
  end

  override Components.Password.Input do
    set :field_class, "jidoka-auth-field"
    set :label_class, "jidoka-auth-label"
    set :input_class, "jidoka-auth-input"
    set :input_class_with_error, "jidoka-auth-input jidoka-auth-input-error"
    set :submit_class, "jidoka-auth-submit"
    set :error_ul, "jidoka-auth-field-errors"
    set :error_li, nil
    set :identity_input_label, "Email"
    set :identity_input_placeholder, nil
    set :password_input_label, "Password"
    set :password_confirmation_input_label, "Confirm password"
    set :remember_me_class, "jidoka-auth-field"
    set :remember_me_input_label, "Remember me"
    set :checkbox_label_class, "jidoka-auth-label"
  end

  override Components.SignOut do
    set :root_class, "jidoka-auth-panel jidoka-sign-out-panel"
    set :h2_class, "jidoka-auth-heading"
    set :h2_text, "Sign out"
    set :info_text, "End this local Jidoka session?"
    set :info_text_class, "jidoka-sign-out-copy"
    set :form_class, nil
    set :button_text, "Sign out"
    set :button_class, "jidoka-auth-submit"
  end
end

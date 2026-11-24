defmodule JidokaWeb.AuthOverrides do
  @moduledoc false

  use AshAuthentication.Phoenix.Overrides

  alias AshAuthentication.Phoenix.{Components, SignOutLive}

  override SignOutLive do
    set :root_class, "jidoka-auth-page"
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

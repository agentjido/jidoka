defmodule JidokaLink.Operations.Onboarding do
  @moduledoc false

  @doc "Returns the registered onboarding operations."
  def operations do
    [
      local: [
        status: 1,
        access: 2,
        scan: 1,
        providers: 1,
        put_credential: 3,
        put_name: 2,
        finish: 3
      ]
    ]
  end

  @doc "Dispatches an in-process onboarding operation."
  def local({:status, user}), do: Jidoka.onboarding_status(user)
  def local({:access, surface, user}), do: Jidoka.onboarding_access(surface, user)
  def local({:providers, user}), do: Jidoka.onboarding_providers(user)

  def local({:scan, user}) do
    Jidoka.scan_onboarding_models(
      user,
      Application.get_env(:jidoka, :onboarding_scan_options, [])
    )
  end

  def local({:put_credential, user, provider, key}) do
    Jidoka.put_onboarding_credential(user, provider, key)
  end

  def local({:put_name, user, name}), do: Jidoka.put_onboarding_name(user, name)

  def local({:finish, user, name, model}) do
    Jidoka.finish_onboarding(
      user,
      name,
      model,
      Application.get_env(:jidoka, :onboarding_verify_options, [])
    )
  end
end

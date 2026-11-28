defmodule Jidoka.Onboarding.Access do
  @moduledoc false

  alias Jidoka.Accounts
  alias Jidoka.Accounts.User

  @type surface ::
          :local_registration
          | :mcp
          | :onboarding
          | :owner_mutation
          | :protected
          | :registration
          | :scan
  @type denial ::
          :access_denied
          | :already_complete
          | :local_device_required
          | :owner_required
          | :registration_closed
          | :setup_required
  @type decision :: :allow | {:deny, denial()}

  @doc "Selects the allowed route from the authentication and onboarding state."
  @spec decide(
          surface() | term(),
          boolean(),
          boolean(),
          User.t() | nil,
          :desktop | :hosted | term()
        ) :: decision()
  def decide(surface, true, _owner_registered?, _user, profile)
      when surface in [:protected, :mcp] and profile in [:desktop, :hosted],
      do: :allow

  def decide(surface, false, _owner_registered?, _user, profile)
      when surface in [:protected, :mcp] and profile in [:desktop, :hosted],
      do: {:deny, :setup_required}

  def decide(:onboarding, true, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:onboarding, false, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: :allow

  def decide(:registration, _completed?, true, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :registration_closed}

  def decide(:registration, true, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :registration_closed}

  def decide(:registration, false, false, _user, profile) when profile in [:desktop, :hosted],
    do: :allow

  def decide(:local_registration, completed?, owner_registered?, user, :desktop),
    do: decide(:registration, completed?, owner_registered?, user, :desktop)

  def decide(:local_registration, _completed?, _owner_registered?, _user, :hosted),
    do: {:deny, :local_device_required}

  def decide(:scan, true, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:scan, false, _owner_registered?, _user, :desktop), do: :allow

  def decide(:scan, false, _owner_registered?, user, :hosted) do
    if Accounts.owner?(user), do: :allow, else: {:deny, :owner_required}
  end

  def decide(:owner_mutation, true, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:owner_mutation, false, _owner_registered?, user, profile)
      when profile in [:desktop, :hosted] do
    if Accounts.owner?(user), do: :allow, else: {:deny, :owner_required}
  end

  def decide(_surface, _completed?, _owner_registered?, _user, _profile),
    do: {:deny, :access_denied}
end

defmodule Jidoka.Onboarding.Access do
  @moduledoc false

  alias Jidoka.Accounts.User

  @type surface :: :mcp | :onboarding | :owner_mutation | :protected | :registration | :scan
  @type denial ::
          :access_denied
          | :already_complete
          | :owner_required
          | :registration_closed
          | :setup_required
  @type decision :: :allow | {:deny, denial()}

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

  def decide(:scan, true, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:scan, false, _owner_registered?, _user, :desktop), do: :allow
  def decide(:scan, false, _owner_registered?, %User{account_slot: "owner"}, :hosted), do: :allow
  def decide(:scan, false, _owner_registered?, _user, :hosted), do: {:deny, :owner_required}

  def decide(:owner_mutation, true, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:owner_mutation, false, _owner_registered?, %User{account_slot: "owner"}, profile)
      when profile in [:desktop, :hosted],
      do: :allow

  def decide(:owner_mutation, false, _owner_registered?, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :owner_required}

  def decide(_surface, _completed?, _owner_registered?, _user, _profile),
    do: {:deny, :access_denied}
end

defmodule Jidoka.Onboarding.Access do
  @moduledoc false

  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.Snapshot

  @type surface :: :mcp | :onboarding | :owner_mutation | :protected | :registration | :scan
  @type denial ::
          :access_denied
          | :already_complete
          | :owner_required
          | :registration_closed
          | :setup_required
  @type decision :: :allow | {:deny, denial()}

  @spec decide(surface() | term(), Snapshot.t(), User.t() | nil, :desktop | :hosted | term()) ::
          decision()
  def decide(:protected, %Snapshot{phase: :complete}, _user, profile)
      when profile in [:desktop, :hosted],
      do: :allow

  def decide(:protected, %Snapshot{}, _user, profile) when profile in [:desktop, :hosted],
    do: {:deny, :setup_required}

  def decide(:mcp, %Snapshot{phase: :complete}, _user, profile)
      when profile in [:desktop, :hosted],
      do: :allow

  def decide(:mcp, %Snapshot{}, _user, profile) when profile in [:desktop, :hosted],
    do: {:deny, :setup_required}

  def decide(:onboarding, %Snapshot{phase: :complete}, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:onboarding, %Snapshot{}, _user, profile) when profile in [:desktop, :hosted],
    do: :allow

  def decide(:registration, %Snapshot{owner_registered?: true}, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :registration_closed}

  def decide(:registration, %Snapshot{phase: :complete}, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :registration_closed}

  def decide(:registration, %Snapshot{}, _user, profile) when profile in [:desktop, :hosted],
    do: :allow

  def decide(:scan, %Snapshot{phase: :complete}, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:scan, %Snapshot{}, _user, :desktop), do: :allow

  def decide(:scan, %Snapshot{}, %User{account_slot: "owner"}, :hosted), do: :allow
  def decide(:scan, %Snapshot{}, _user, :hosted), do: {:deny, :owner_required}

  def decide(:owner_mutation, %Snapshot{phase: :complete}, _user, profile)
      when profile in [:desktop, :hosted],
      do: {:deny, :already_complete}

  def decide(:owner_mutation, %Snapshot{}, %User{account_slot: "owner"}, profile)
      when profile in [:desktop, :hosted],
      do: :allow

  def decide(:owner_mutation, %Snapshot{}, _user, profile) when profile in [:desktop, :hosted],
    do: {:deny, :owner_required}

  def decide(_surface, %Snapshot{}, _user, _profile), do: {:deny, :access_denied}
end

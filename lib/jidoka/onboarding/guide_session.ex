defmodule Jidoka.Onboarding.GuideSession do
  @moduledoc "Serializes access to the one transient onboarding Guide Agent."

  use GenServer

  alias Jidoka.Onboarding.GuideAgent

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec get() :: {:ok, Jido.Agent.instance()}
  def get, do: GenServer.call(__MODULE__, :get)

  @spec reset(keyword()) :: {:ok, Jido.Agent.instance()} | {:error, term()}
  def reset(opts \\ []), do: GenServer.call(__MODULE__, {:reset, opts})

  @spec sync(boolean(), Jidoka.Accounts.User.t() | nil) ::
          {:ok, Jido.Agent.instance()} | {:error, term()}
  def sync(completed?, owner), do: GenServer.call(__MODULE__, {:sync, completed?, owner})

  @spec transition(GuideAgent.event(), map()) ::
          {:ok, Jido.Agent.instance()} | {:error, term()}
  def transition(event, data \\ %{}), do: GenServer.call(__MODULE__, {:transition, event, data})

  @impl GenServer
  def init(opts) do
    {:ok, guide} = GuideAgent.new(opts)
    {:ok, guide}
  end

  @impl GenServer
  def handle_call(:get, _from, guide), do: {:reply, {:ok, guide}, guide}

  def handle_call({:reset, opts}, _from, guide) do
    case GuideAgent.new(opts) do
      {:ok, next} -> {:reply, {:ok, next}, next}
      {:error, reason} -> {:reply, {:error, reason}, guide}
    end
  end

  def handle_call({:sync, completed?, owner}, _from, guide) do
    guide_completed? = match?(%DateTime{}, guide.state.completed_at)

    result =
      cond do
        completed? and not guide_completed? ->
          GuideAgent.new(owner_options(owner, completed_at: DateTime.utc_now()))

        not completed? and guide_completed? ->
          GuideAgent.new(owner_options(owner))

        true ->
          sync_active_owner(guide, owner)
      end

    case result do
      {:ok, synced} -> {:reply, {:ok, synced}, synced}
      {:error, reason} -> {:reply, {:error, reason}, guide}
    end
  end

  def handle_call({:transition, event, data}, _from, guide) do
    case GuideAgent.transition(guide, event, data) do
      {:ok, next, _directives} -> {:reply, {:ok, next}, next}
      {:error, reason} -> {:reply, {:error, reason}, guide}
    end
  end

  defp owner_options(owner, opts \\ [])
  defp owner_options(nil, opts), do: opts

  defp owner_options(owner, opts) do
    Keyword.merge(opts,
      owner_registered?: true,
      owner_name: owner.name,
      owner_email: to_string(owner.email)
    )
  end

  defp sync_active_owner(guide, owner) do
    with {:ok, guide} <- GuideAgent.sync_owner(guide, owner) do
      reconcile_owner_scene(guide, owner)
    end
  end

  defp reconcile_owner_scene(
         %{state: %{fsm: %{current: :owner_registration}}} = guide,
         owner
       )
       when not is_nil(owner) do
    case GuideAgent.transition(guide, :owner_registered, %{
           owner_registered?: true,
           owner_name: owner.name,
           owner_email: to_string(owner.email),
           connection: guide.state.connection
         }) do
      {:ok, next, _directives} -> {:ok, next}
      {:error, _reason} = error -> error
    end
  end

  defp reconcile_owner_scene(guide, _owner), do: {:ok, guide}
end

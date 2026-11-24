defmodule JidokaLink.Operations.Onboarding do
  @moduledoc false

  alias Jidoka.Onboarding
  alias Jidoka.Onboarding.GuideAgent

  def operations do
    [
      local: [
        guide: 0,
        guide_error: 1,
        access: 2,
        start: 1,
        choose_connection: 1,
        reset_connection: 0,
        reconcile_owner: 0,
        begin_scan: 0,
        scan: 0,
        begin_finish: 0,
        finish_setup: 0,
        fail_finish: 1
      ]
    ]
  end

  def local(:guide), do: guide_view(Onboarding.guide())
  def local({:guide_error, opts}), do: guide_view(GuideAgent.new(opts))
  def local({:access, surface, user}), do: Onboarding.access(surface, user)
  def local({:start, name}), do: Onboarding.start(name)
  def local({:choose_connection, connection}), do: Onboarding.choose_connection(connection)
  def local(:reset_connection), do: Onboarding.reset_connection()
  def local(:reconcile_owner), do: Onboarding.reconcile_owner()
  def local(:begin_scan), do: Onboarding.begin_scan()
  def local(:begin_finish), do: Onboarding.begin_finish()
  def local({:fail_finish, error}), do: Onboarding.fail_finish(error)

  def local(:scan),
    do: Onboarding.scan(Application.get_env(:jidoka, :onboarding_scan_options, []))

  def local(:finish_setup) do
    opts = Application.get_env(:jidoka, :onboarding_verify_options, [])

    with {:ok, _snapshot} <- Onboarding.verify_connection(opts), do: Onboarding.finish_setup()
  end

  defp guide_view({:ok, agent}) do
    {:ok,
     %{
       id: agent.id,
       snapshot: GuideAgent.snapshot(agent),
       state: Map.take(agent.state, [:activity, :error, :fsm])
     }}
  end

  defp guide_view({:error, _reason} = error), do: error
end

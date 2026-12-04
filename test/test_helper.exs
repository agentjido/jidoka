for dependency <- [:mimic, :req_llm] do
  {:ok, _} = Application.ensure_all_started(dependency)
end

# Register mocks before tests load in parallel so coverage can restore the original modules.
for dependency <- [
      Ash,
      ExAws,
      Jido,
      Jido.AgentServer,
      Jido.Persistence.Store,
      Jidoka,
      Jidoka.Accounts,
      Jidoka.Agents,
      Jidoka.Agents.Catalog,
      Jidoka.Chat,
      Jidoka.Chat.Store,
      Jidoka.Inference,
      Jidoka.Onboarding,
      Jidoka.Realm,
      Jidoka.Runtime,
      Jidoka.Settings,
      Jidoka.Storage,
      Jidoka.Storage.ObjectStore.Backend.VFS,
      Jidoka.System,
      JidokaLink,
      JidokaWeb.Endpoint,
      LLMDB,
      ReqLLM
    ] do
  Mimic.copy(dependency)
end

ExUnit.start()

if Process.whereis(Jidoka.ApplicationSupervisor) do
  repo = Jidoka.Storage.repo()
  repo_config = Application.get_env(:jidoka, repo, [])

  if Process.whereis(repo) && repo_config[:pool] == Ecto.Adapters.SQL.Sandbox do
    Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
  end
end

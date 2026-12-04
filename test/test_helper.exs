for dependency <- [:mimic, :req_llm] do
  {:ok, _} = Application.ensure_all_started(dependency)
end

Mimic.copy(Ash)
Mimic.copy(ExAws)
Mimic.copy(Jido)
Mimic.copy(Jido.AgentServer)
Mimic.copy(Jidoka.Agents.Catalog)
Mimic.copy(ReqLLM)
Mimic.copy(Jidoka.Chat.Store)
Mimic.copy(Jidoka.Settings)
ExUnit.start()

if Process.whereis(Jidoka.ApplicationSupervisor) do
  repo = Jidoka.Storage.repo()
  repo_config = Application.get_env(:jidoka, repo, [])

  if Process.whereis(repo) && repo_config[:pool] == Ecto.Adapters.SQL.Sandbox do
    Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
  end
end

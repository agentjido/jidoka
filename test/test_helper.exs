Mimic.copy(Ash)
Mimic.copy(ExAws)
Mimic.copy(Jido)
Mimic.copy(Jido.AgentServer)
Mimic.copy(Jidoka.Agents.Catalog)
Mimic.copy(ReqLLM)
Mimic.copy(Jidoka.Chat.Store)
Mimic.copy(Jidoka.Settings)
ExUnit.start()

repo = Jidoka.Storage.repo()

repo_config = Application.get_env(:jidoka, repo, [])

if not is_nil(Process.whereis(repo)) and
     Keyword.get(repo_config, :pool) == Ecto.Adapters.SQL.Sandbox do
  Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
end

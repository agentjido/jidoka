Mimic.copy(ReqLLM)
ExUnit.start()

repo = Jidoka.Storage.Database.repo()

repo_config = Application.get_env(:jidoka, repo, [])

if not is_nil(Process.whereis(repo)) and
     Keyword.get(repo_config, :pool) == Ecto.Adapters.SQL.Sandbox do
  Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
end

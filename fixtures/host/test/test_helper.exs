ExUnit.start()

for repo <- Enum.uniq([Pickle.Repo, Jidoka.Storage.repo()]) do
  Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
end

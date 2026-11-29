unless Mix.env() == :dev and Jidoka.Authentication.profile() == :hosted do
  Mix.raise("Run these seeds only with the PostgreSQL development build.")
end

email = Application.fetch_env!(:jidoka, :owner_email)

case Jidoka.Accounts.claim_local_owner("Owner", email) do
  {:ok, _owner} -> Mix.shell().info("Created the development owner.")
  {:error, :owner_exists} -> Mix.shell().info("The development owner already exists.")
  {:error, reason} -> Mix.raise("Could not create the development owner (#{reason}).")
end

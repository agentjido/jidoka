import Config

if email = System.get_env("JIDOKA_OWNER_EMAIL") do
  config :jidoka, :owner_email, email |> String.trim() |> String.downcase()
end

if sender = System.get_env("JIDOKA_AUTH_MAIL_FROM") do
  config :jidoka, :auth_mail_from, sender
end

if key = System.get_env("JIDOKA_POSTMARK_API_KEY") do
  config :jidoka, Jidoka.Mailer, adapter: Swoosh.Adapters.Postmark, api_key: key
  config :jidoka, :auth_mail_delivery, true
end

if origin = System.get_env("JIDOKA_AUTH_ORIGIN") do
  uri = URI.parse(origin)

  unless is_binary(uri.host) and uri.path in [nil, "", "/"] and is_nil(uri.query) and
           is_nil(uri.fragment) and is_nil(uri.userinfo) and
           (uri.scheme == "https" or
              (uri.scheme == "http" and uri.host in ["localhost", "127.0.0.1", "::1"])) do
    raise "JIDOKA_AUTH_ORIGIN must be an HTTPS origin or a loopback HTTP origin"
  end

  config :jidoka, :auth_origin, origin
end

auth_origin =
  System.get_env("JIDOKA_AUTH_ORIGIN") ||
    if(config_env() == :dev, do: "http://localhost:4000")

providers =
  for {provider, env} <- [github: "GITHUB", google: "GOOGLE"],
      id = System.get_env("JIDOKA_#{env}_CLIENT_ID"),
      secret = System.get_env("JIDOKA_#{env}_CLIENT_SECRET"),
      is_binary(auth_origin),
      is_binary(id) and id != "" and is_binary(secret) and secret != "",
      into: %{} do
    {provider,
     %{
       client_id: id,
       client_secret: secret,
       redirect_uri: String.trim_trailing(auth_origin, "/") <> "/auth"
     }}
  end

config :jidoka, :auth_providers, providers

if clients = System.get_env("JIDOKA_LINK_CLIENTS") do
  case JSON.decode(clients) do
    {:ok, clients} when is_list(clients) -> config :jidoka, :link_clients, clients
    _other -> raise "JIDOKA_LINK_CLIENTS must be a JSON array"
  end
end

if ids = System.get_env("JIDOKA_OPERATOR_AGENT_IDS") do
  config :jidoka,
         :operator_agent_ids,
         ids |> String.split(",", trim: true) |> Enum.map(&String.trim/1)
end

storage = Application.fetch_env!(:jidoka, :storage)

if config_env() == :prod and storage.target == :desktop do
  config :jidoka, :upgrade_repository, System.get_env("JIDOKA_UPGRADE_REPOSITORY")
end

s3_endpoint = System.get_env("JIDOKA_S3_ENDPOINT") || System.get_env("AWS_ENDPOINT_URL_S3")

s3 =
  case s3_endpoint do
    nil ->
      if config_env() == :prod do
        raise "environment variable JIDOKA_S3_ENDPOINT or AWS_ENDPOINT_URL_S3 is missing"
      else
        nil
      end

    endpoint ->
      endpoint_uri = URI.parse(endpoint)

      unless endpoint_uri.scheme in ["http", "https"] and is_binary(endpoint_uri.host) and
               endpoint_uri.path in [nil, "", "/"] and endpoint_uri.query in [nil, ""] and
               is_nil(endpoint_uri.fragment) and is_nil(endpoint_uri.userinfo) do
        raise "the S3 endpoint must be an HTTP or HTTPS origin without a path"
      end

      bucket =
        System.get_env("JIDOKA_S3_BUCKET") ||
          raise "environment variable JIDOKA_S3_BUCKET is missing"

      region = System.get_env("JIDOKA_S3_REGION") || System.get_env("AWS_REGION") || "us-east-1"

      client_config = [
        http_client: ExAws.Request.Req,
        scheme: endpoint_uri.scheme <> "://",
        host: endpoint_uri.host,
        port: endpoint_uri.port,
        region: region,
        virtual_host: false
      ]

      %{bucket: bucket, client_config: client_config, region: region}
  end

filesystems = fn root ->
  objects =
    case s3 do
      nil ->
        %{
          adapter: Jido.VFS.Adapter.Local,
          adapter_opts: [prefix: Path.join([root, "stores", "objects"])]
        }

      _s3 ->
        %{
          adapter: Jido.VFS.Adapter.S3,
          adapter_opts: {Jidoka.Storage.S3, :adapter_options, []}
        }
    end

  %{
    workspace: %{adapter: Jido.VFS.Adapter.InMemory, adapter_opts: []},
    objects: objects
  }
end

case s3 do
  nil ->
    config :jidoka, Jidoka.Storage.S3, enabled: false

  s3 ->
    config :jidoka, Jidoka.Storage.S3,
      enabled: true,
      client: Jidoka.Storage.S3.Client.ExAws,
      client_config: s3.client_config,
      credentials: :vault,
      bucket: s3.bucket,
      region: s3.region,
      encryption: :aes256,
      startup_attempts: 30,
      startup_backoff_ms: 500

    config :jidoka, Jidoka.Storage.ObjectStore,
      backend_opts: [filesystem: :objects, write_opts: [encryption: "AES256"]]
end

# The storage target is already compiled. This file only loads values that can
# change for each run, such as paths, ports, connection data, and secrets.
if System.get_env("PHX_SERVER") do
  config :jidoka, JidokaWeb.Endpoint, server: true
end

case System.get_env("JIDOKA_RUNTIME_ENABLED") do
  "true" -> config :jidoka, :jido_enabled, true
  "false" -> config :jidoka, :jido_enabled, false
  nil -> :ok
  _ -> raise "JIDOKA_RUNTIME_ENABLED must be true or false"
end

http_port = String.to_integer(System.get_env("PORT", "4000"))

config :jidoka, JidokaWeb.Endpoint,
  http: [port: http_port],
  url: [host: "localhost", port: http_port, scheme: "http"]

case {config_env(), storage.target} do
  {:dev, :server} ->
    data_root = System.get_env("JIDOKA_HOME", Path.expand("../tmp/dev-home", __DIR__))

    config :jidoka, :data_root, data_root
    config :jidoka, :filesystems, filesystems.(data_root)

    config :jidoka, Jidoka.Repo.Postgres,
      username: "postgres",
      password: "postgres",
      hostname: "localhost",
      database: System.get_env("JIDOKA_DATABASE", "jidoka_dev"),
      stacktrace: true,
      show_sensitive_data_on_connection_error: true,
      pool_size: 10

  {:dev, :desktop} ->
    data_root = System.get_env("JIDOKA_HOME", Path.expand("../tmp/dev-home", __DIR__))

    config :jidoka, :data_root, data_root
    config :jidoka, :filesystems, filesystems.(data_root)

    config :jidoka, Jidoka.Repo.Sqlite,
      database: Path.join([data_root, "state", "jidoka.sqlite3"]),
      encryption: false,
      experimental: [:index_method],
      stacktrace: true,
      show_sensitive_data_on_connection_error: true,
      pool_size: 1,
      timeout: 15_000,
      busy_timeout: 20_000,
      default_transaction_mode: :immediate

  {:test, :server} ->
    partition = System.get_env("MIX_TEST_PARTITION")
    data_root = Path.expand("../tmp", __DIR__)

    config :jidoka, :data_root, data_root
    config :jidoka, :filesystems, filesystems.(data_root)

    config :jidoka, Jidoka.Repo.Postgres,
      username: "postgres",
      password: "postgres",
      hostname: "localhost",
      database: "jidoka_test#{partition}",
      pool: Ecto.Adapters.SQL.Sandbox,
      pool_size: System.schedulers_online() * 2

  {:test, :desktop} ->
    partition = System.get_env("MIX_TEST_PARTITION")
    data_root = Path.expand("../tmp", __DIR__)
    database = Path.join(data_root, "jidoka_test#{partition}.sqlite3")

    config :jidoka, :data_root, data_root
    config :jidoka, :filesystems, filesystems.(data_root)

    config :jidoka, Jidoka.Repo.Sqlite,
      database: database,
      encryption: false,
      experimental: [:index_method],
      pool_size: 1,
      timeout: 15_000,
      busy_timeout: 20_000,
      default_transaction_mode: :immediate

  _other ->
    :ok
end

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :jidoka, JidokaWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/jidoka_web/router\.ex$"E,
        ~r"lib/jidoka_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  config :jidoka, :filesystems, filesystems.(nil)

  case storage.target do
    :server ->
      database_url =
        System.get_env("DATABASE_URL") ||
          raise """
          environment variable DATABASE_URL is missing.
          For example: ecto://USER:PASS@HOST/DATABASE
          """

      if data_root = System.get_env("JIDOKA_HOME") do
        config :jidoka, :data_root, data_root
      end

      maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

      config :jidoka, Jidoka.Repo.Postgres,
        url: database_url,
        pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
        socket_options: maybe_ipv6

    :desktop ->
      data_root = System.get_env("JIDOKA_HOME", Path.join(System.user_home!(), ".jido"))

      database_key =
        System.get_env("JIDOKA_DATABASE_KEY_HEX") ||
          raise "environment variable JIDOKA_DATABASE_KEY_HEX is missing"

      unless String.match?(database_key, ~r/\A[0-9a-fA-F]{64}\z/) do
        raise "environment variable JIDOKA_DATABASE_KEY_HEX must contain 64 hexadecimal characters"
      end

      config :jidoka, Jidoka.Repo.Sqlite,
        database: Path.join([data_root, "state", "jidoka.sqlite3"]),
        encryption: [cipher: "aegis256", key: database_key],
        experimental: [:index_method],
        pool_size: 1,
        timeout: 15_000,
        busy_timeout: 20_000,
        default_transaction_mode: :immediate

      config :jidoka, :data_root, data_root

      System.delete_env("JIDOKA_DATABASE_KEY_HEX")
  end

  case System.get_env("JIDOKA_VAULT_KEY") do
    nil ->
      :ok

    encoded ->
      vault_key =
        case Base.decode64(String.trim(encoded)) do
          {:ok, key} when byte_size(key) == 32 ->
            key

          _error ->
            raise "environment variable JIDOKA_VAULT_KEY must contain a 32-byte base64 key"
        end

      config :jidoka, Jidoka.Vault, key: vault_key
      System.delete_env("JIDOKA_VAULT_KEY")
  end

  case {System.get_env("JIDOKA_DATA_LOCK_PATH"), System.get_env("JIDOKA_DATA_LOCK_OWNER")} do
    {nil, nil} ->
      :ok

    {path, owner} when is_binary(path) and is_binary(owner) ->
      config :jidoka, :release_data_lock, %{path: path, owner: owner}
      System.delete_env("JIDOKA_DATA_LOCK_PATH")
      System.delete_env("JIDOKA_DATA_LOCK_OWNER")

    _partial_lock ->
      raise "JIDOKA_DATA_LOCK_PATH and JIDOKA_DATA_LOCK_OWNER must be set together"
  end

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  config :jidoka, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  endpoint_config =
    case storage.target do
      :desktop ->
        host = System.get_env("PHX_HOST", "127.0.0.1")

        [
          url: [host: host, port: http_port, scheme: "http"],
          http: [ip: {127, 0, 0, 1}, port: http_port]
        ]

      :server ->
        host = System.get_env("PHX_HOST", "example.com")

        [
          url: [host: host, port: 443, scheme: "https"],
          # Enable IPv6 and bind on all interfaces.
          http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: http_port]
        ]
    end

  config :jidoka, JidokaWeb.Endpoint, endpoint_config ++ [secret_key_base: secret_key_base]
end

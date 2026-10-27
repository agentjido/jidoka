import Config

storage = Application.fetch_env!(:jidoka, :storage)
runtime_target = System.get_env("JIDOKA_TARGET")

if runtime_target && runtime_target != Atom.to_string(storage.target) do
  raise "JIDOKA_TARGET=#{inspect(runtime_target)} does not match compiled target #{storage.target}"
end

if config_env() == :prod and is_nil(runtime_target) do
  raise "JIDOKA_TARGET must be set to #{storage.target}"
end

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/jidoka start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :jidoka, JidokaWeb.Endpoint, server: true
end

http_port = String.to_integer(System.get_env("PORT", "4000"))

config :jidoka, JidokaWeb.Endpoint, http: [port: http_port]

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
  case storage.target do
    :server ->
      database_url =
        System.get_env("DATABASE_URL") ||
          raise """
          environment variable DATABASE_URL is missing.
          For example: ecto://USER:PASS@HOST/DATABASE
          """

      maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

      config :jidoka, Jidoka.Repo.Postgres,
        url: database_url,
        pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
        socket_options: maybe_ipv6

    :desktop ->
      data_root = System.get_env("JIDO_HOME", Path.join(System.user_home!(), ".jido"))

      config :jidoka, Jidoka.Repo.Sqlite,
        database: Path.join([data_root, "state", "jidoka.sqlite3"]),
        pool_size: 1,
        timeout: 15_000,
        default_transaction_mode: :immediate,
        busy_timeout: 20_000
  end

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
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

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :jidoka, JidokaWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :jidoka, JidokaWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :jidoka, Jidoka.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://swoosh.hexdocs.pm/Swoosh.html#module-installation for details.
end

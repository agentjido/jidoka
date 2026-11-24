defmodule JidokaLink.ACP do
  @moduledoc "Runs a text ACP agent over stdio against a running Jidoka instance."

  alias Arbor.ACP.Agent
  alias JidokaLink.ACP.{Handler, Socket}

  @doc "Connects to native Link using JIDOKA_LINK_URL, JIDOKA_LINK_TOKEN and JIDOKA_ACP_AGENT_ID."
  def run do
    with :ok <- route_logs_to_stderr(),
         {:ok, _apps} <- Application.ensure_all_started(:arbor_acp),
         {:ok, _apps} <- Application.ensure_all_started(:websockex),
         agent_id when is_binary(agent_id) and byte_size(agent_id) in 1..64 <-
           System.get_env("JIDOKA_ACP_AGENT_ID"),
         {:ok, socket} <-
           Socket.start_link(
             System.get_env("JIDOKA_LINK_URL"),
             System.get_env("JIDOKA_LINK_TOKEN")
           ) do
      run_agent(socket, agent_id)
    else
      nil -> {:error, :missing_agent_id}
      invalid when is_binary(invalid) -> {:error, :invalid_agent_id}
      {:error, _reason} = error -> error
    end
  end

  defp route_logs_to_stderr do
    case :logger.get_handler_config(:default) do
      {:ok, %{module: :logger_std_h, config: %{type: :standard_io} = config} = handler} ->
        with :ok <- :logger.remove_handler(:default) do
          opts = Map.drop(handler, [:id, :module])

          :logger.add_handler(:default, :logger_std_h, %{
            opts
            | config: %{config | type: :standard_error}
          })
        end

      _handler ->
        :ok
    end
  end

  defp run_agent(socket, agent_id) do
    {:ok, tasks} = Task.Supervisor.start_link()

    try do
      Agent.run(
        options(agent_id, &Socket.request(socket, &1), &Socket.with_events(socket, &1, &2), tasks)
      )
    after
      Supervisor.stop(tasks)
      Socket.close(socket)
    end
  end

  @doc false
  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @doc false
  def start_link(opts) do
    opts
    |> Keyword.fetch!(:agent_id)
    |> options(
      Keyword.fetch!(opts, :request),
      Keyword.fetch!(opts, :events),
      Keyword.fetch!(opts, :tasks)
    )
    |> Keyword.merge(Keyword.take(opts, [:transport]))
    |> Agent.start_link()
  end

  defp options(agent_id, request, events, tasks) do
    [
      handler: Handler,
      handler_opts: [agent_id: agent_id, request: request, events: events, tasks: tasks],
      agent_info: %{"name" => "Jidoka", "version" => "0.1.0"},
      agent_capabilities: %{},
      pending_request_timeout: 125_000,
      handler_request_timeout: 12_000
    ]
  end
end

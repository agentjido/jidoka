defmodule Jidoka.Data.DesktopLock do
  @moduledoc """
  Holds the exclusive filesystem lock for one canonical Desktop data root.

  The release launcher can create the lock before migration and pass its token
  to the migration VM and the final application VM. The final VM adopts the
  lock and removes it when the application stops.
  """

  use GenServer

  @lock_directory ".jidoka-desktop.lock"
  @owner_file "owner"

  @type handle :: %{
          root: Path.t(),
          path: Path.t(),
          token: String.t(),
          owner?: boolean()
        }

  @doc false
  def child_spec(opts) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [opts]},
      restart: :permanent,
      type: :worker
    }
  end

  @doc "Starts the long-lived Desktop data-root lock owner."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "Gets the canonical Desktop data root from the selected Repo configuration."
  @spec data_root() :: Path.t()
  def data_root do
    database =
      :jidoka
      |> Application.fetch_env!(Jidoka.SqliteRepo)
      |> Keyword.fetch!(:database)

    state = database |> Path.expand() |> Path.dirname()
    if Path.basename(state) == "state", do: Path.dirname(state), else: state
  end

  @doc "Gets the selected SQLite database path."
  @spec database_path() :: Path.t()
  def database_path do
    :jidoka
    |> Application.fetch_env!(Jidoka.SqliteRepo)
    |> Keyword.fetch!(:database)
    |> Path.expand()
  end

  @doc "Acquires the lock and returns a handle for explicit release."
  @spec acquire(keyword()) :: {:ok, handle()} | {:error, term()}
  def acquire(opts \\ []) do
    root = opts |> Keyword.get_lazy(:root, &data_root/0) |> canonical_root()
    state = Path.join(root, "state")
    lock_path = Path.join(state, @lock_directory)
    token = Keyword.get(opts, :token) || System.get_env("JIDOKA_DESKTOP_LOCK_TOKEN") || token()

    with :ok <- File.mkdir_p(state),
         result <- acquire_path(root, lock_path, token, opts, 0) do
      result
    end
  end

  @doc "Releases a lock handle owned by this process."
  @spec release(handle()) :: :ok
  def release(%{owner?: false}), do: :ok

  def release(%{owner?: true, path: path}) do
    _ = File.rm(Path.join(path, @owner_file))
    _ = File.rmdir(path)
    :ok
  end

  @doc "Runs one operation while the Desktop data-root lock is held."
  @spec with_lock((-> result), keyword()) :: result | {:error, term()} when result: term()
  def with_lock(operation, opts \\ []) when is_function(operation, 0) do
    case acquire(opts) do
      {:ok, handle} ->
        try do
          operation.()
        after
          release(handle)
        end

      {:error, _reason} = error ->
        error
    end
  end

  @impl true
  def init(opts) do
    case acquire(opts) do
      {:ok, handle} -> {:ok, handle}
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def terminate(_reason, handle) do
    release(handle)
  end

  defp acquire_path(root, lock_path, token, opts, attempt) when attempt < 2 do
    case File.mkdir(lock_path) do
      :ok ->
        owner = owner(token)

        case File.write(Path.join(lock_path, @owner_file), encode_owner(owner), [:write]) do
          :ok ->
            {:ok, %{root: root, path: lock_path, token: token, owner?: true}}

          {:error, reason} ->
            _ = File.rmdir(lock_path)
            {:error, {:desktop_lock_failed, reason}}
        end

      {:error, :eexist} ->
        existing_lock(root, lock_path, token, opts, attempt)

      {:error, reason} ->
        {:error, {:desktop_lock_failed, reason}}
    end
  end

  defp acquire_path(_root, _lock_path, _token, _opts, _attempt),
    do: {:error, :desktop_data_root_locked}

  defp existing_lock(root, lock_path, token, opts, attempt) do
    case read_owner(lock_path) do
      {:ok, %{token: ^token, pid: pid}} ->
        mode = Keyword.get(opts, :mode) || System.get_env("JIDOKA_DESKTOP_LOCK_MODE")

        owner? =
          case mode do
            "borrow" -> false
            "adopt" -> true
            _other -> pid == System.pid()
          end

        {:ok, %{root: root, path: lock_path, token: token, owner?: owner?}}

      {:ok, %{pid: pid}} ->
        if Keyword.get(opts, :recover_stale?, true) and not pid_alive?(pid) do
          recover_stale(lock_path)
          acquire_path(root, lock_path, token, opts, attempt + 1)
        else
          {:error, :desktop_data_root_locked}
        end

      {:error, _reason} ->
        {:error, :desktop_data_root_locked}
    end
  end

  defp read_owner(lock_path) do
    with {:ok, contents} <- File.read(Path.join(lock_path, @owner_file)),
         [pid_line, token_line, _acquired_line] <- String.split(contents, "\n", trim: true),
         "pid=" <> pid <- pid_line,
         "token=" <> token <- token_line do
      {:ok, %{pid: pid, token: token}}
    else
      _other -> {:error, :invalid_owner}
    end
  end

  defp recover_stale(lock_path) do
    _ = File.rm(Path.join(lock_path, @owner_file))
    File.rmdir(lock_path)
  end

  defp pid_alive?(pid) when is_binary(pid) do
    case :os.type() do
      {:unix, _name} ->
        case System.cmd("kill", ["-0", pid], stderr_to_stdout: true) do
          {_output, 0} -> true
          {_output, _status} -> false
        end

      _other ->
        true
    end
  rescue
    _exception -> true
  end

  defp owner(token) do
    %{pid: System.pid(), token: token, acquired_at: DateTime.utc_now() |> DateTime.to_iso8601()}
  end

  defp encode_owner(owner) do
    "pid=#{owner.pid}\ntoken=#{owner.token}\nacquired_at=#{owner.acquired_at}\n"
  end

  defp token, do: Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

  defp canonical_root(root) do
    expanded = Path.expand(root)
    :ok = File.mkdir_p(expanded)

    case System.cmd("pwd", ["-P"], cd: expanded, stderr_to_stdout: true) do
      {path, 0} -> String.trim(path)
      {_output, _status} -> expanded
    end
  end
end

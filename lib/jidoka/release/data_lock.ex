defmodule Jidoka.Release.DataLock do
  @moduledoc false

  @lock_name ".jidoka.lock"
  @pid_name "pid"

  @doc "Runs the operation while holding the data directory lock."
  @spec with_lock(Path.t(), keyword(), (-> result)) :: result | {:error, :data_root_locked}
        when result: term()
  def with_lock(database, opts, operation)
      when is_binary(database) and is_list(opts) and is_function(operation, 0) do
    lock_path = lock_path(database, opts)

    case acquire(lock_path, 1) do
      {:ok, :inherited} ->
        operation.()

      {:ok, :acquired} ->
        try do
          operation.()
        after
          release(lock_path, System.pid())
        end

      {:error, :locked} ->
        {:error, :data_root_locked}
    end
  end

  defp lock_path(database, opts) do
    data_root =
      Keyword.get(opts, :data_root) || Application.get_env(:jidoka, :data_root) ||
        database |> Path.dirname() |> Path.dirname()

    data_root
    |> Path.expand()
    |> Path.join(@lock_name)
  end

  defp acquire(lock_path, retries) do
    case File.mkdir(lock_path) do
      :ok ->
        write_owner(lock_path)

      {:error, :eexist} ->
        cond do
          inherited?(lock_path) ->
            {:ok, :inherited}

          retries > 0 and stale?(lock_path) and clear_stale(lock_path) == :ok ->
            acquire(lock_path, retries - 1)

          true ->
            {:error, :locked}
        end

      {:error, _reason} ->
        {:error, :locked}
    end
  end

  defp write_owner(lock_path) do
    case File.write(Path.join(lock_path, @pid_name), System.pid() <> "\n") do
      :ok ->
        {:ok, :acquired}

      {:error, _reason} ->
        _ = File.rmdir(lock_path)
        {:error, :locked}
    end
  end

  defp inherited?(lock_path) do
    with %{path: ^lock_path, owner: owner} when is_binary(owner) <-
           Application.get_env(:jidoka, :release_data_lock),
         {:ok, saved_owner} <- read_owner(lock_path) do
      owner == saved_owner
    else
      _other -> false
    end
  end

  defp stale?(lock_path) do
    case read_owner(lock_path) do
      {:ok, owner} -> not process_alive?(owner)
      {:error, _reason} -> false
    end
  end

  defp read_owner(lock_path) do
    case File.read(Path.join(lock_path, @pid_name)) do
      {:ok, owner} ->
        owner = String.trim(owner)

        if Regex.match?(~r/^\d+$/, owner) and owner != "",
          do: {:ok, owner},
          else: {:error, :invalid_owner}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp process_alive?(owner) do
    case System.cmd("kill", ["-0", owner], stderr_to_stdout: true) do
      {_output, 0} -> true
      {_output, _status} -> false
    end
  rescue
    _exception -> true
  end

  defp clear_stale(lock_path) do
    with :ok <- File.rm(Path.join(lock_path, @pid_name)),
         :ok <- File.rmdir(lock_path) do
      :ok
    else
      _error -> {:error, :locked}
    end
  end

  defp release(lock_path, owner) do
    if read_owner(lock_path) == {:ok, owner} do
      _ = File.rm(Path.join(lock_path, @pid_name))
      _ = File.rmdir(lock_path)
    end

    :ok
  end
end

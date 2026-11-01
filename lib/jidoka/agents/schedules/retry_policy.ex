defmodule Jidoka.Agents.Schedules.RetryPolicy do
  @moduledoc false

  @default_base_ms 1_000
  @default_max_ms 60_000
  @default_max_attempts 5

  @type t :: %{
          required(:base_ms) => pos_integer(),
          required(:max_ms) => pos_integer(),
          required(:max_attempts) => pos_integer()
        }

  @doc false
  @spec config(keyword()) :: {:ok, t()} | {:error, :invalid_schedule_retry_policy}
  def config(opts) when is_list(opts) do
    application = Application.get_env(:jidoka, Jidoka.Agents.Schedules, [])

    policy = %{
      base_ms:
        Keyword.get(
          opts,
          :retry_base_ms,
          Keyword.get(application, :retry_base_ms, @default_base_ms)
        ),
      max_ms:
        Keyword.get(opts, :retry_max_ms, Keyword.get(application, :retry_max_ms, @default_max_ms)),
      max_attempts:
        Keyword.get(
          opts,
          :max_attempts,
          Keyword.get(application, :max_attempts, @default_max_attempts)
        )
    }

    if valid?(policy), do: {:ok, policy}, else: {:error, :invalid_schedule_retry_policy}
  end

  @doc false
  @spec delay(pos_integer(), t()) :: pos_integer()
  def delay(attempt_count, policy) do
    min(policy.base_ms * Integer.pow(2, max(attempt_count - 1, 0)), policy.max_ms)
  end

  defp valid?(policy) do
    is_integer(policy.base_ms) and policy.base_ms > 0 and is_integer(policy.max_ms) and
      policy.max_ms >= policy.base_ms and is_integer(policy.max_attempts) and
      policy.max_attempts > 0
  end
end

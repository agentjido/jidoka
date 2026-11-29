defmodule JidokaLink.ChatPostApproval do
  @moduledoc false

  @valid_for_seconds 300
  @enforce_keys [:credential_id, :principal, :input_digest, :expires_at]
  defstruct @enforce_keys

  @opaque t :: %__MODULE__{
            credential_id: String.t(),
            principal: {:human, String.t()},
            input_digest: binary(),
            expires_at: integer()
          }

  def issue(context, input) do
    %__MODULE__{
      credential_id: context.credential_id,
      principal: context.principal,
      input_digest: digest(input),
      expires_at: System.system_time(:second) + @valid_for_seconds
    }
  end

  def check(
        %__MODULE__{credential_id: id, principal: principal} = approval,
        "chat.post",
        %{credential_id: id, principal: principal},
        input
      ) do
    cond do
      approval.expires_at <= System.system_time(:second) -> {:error, :approval_expired}
      approval.input_digest != digest(input) -> {:error, :approval_mismatch}
      true -> :ok
    end
  end

  def check(_approval, _operation, _context, _input), do: {:error, :approval_mismatch}

  defp digest(input), do: :crypto.hash(:sha256, :erlang.term_to_binary(input, [:deterministic]))
end

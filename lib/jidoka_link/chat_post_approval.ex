defmodule JidokaLink.ChatPostApproval do
  @moduledoc false

  @valid_for_seconds 300
  @enforce_keys [:id, :credential_id, :principal, :input_digest, :expires_at]
  defstruct @enforce_keys

  @opaque t :: %__MODULE__{
            id: String.t(),
            credential_id: String.t(),
            principal: {:human, String.t()},
            input_digest: binary(),
            expires_at: integer()
          }

  @doc "Issues a short-lived approval tied to the credential and the exact post input."
  def issue(context, input) do
    %__MODULE__{
      id: Jido.Id.uuid7(),
      credential_id: context.credential_id,
      principal: context.principal,
      input_digest: digest(input),
      expires_at: System.system_time(:second) + @valid_for_seconds
    }
  end

  @doc "Checks the post operation, credential, input, and approval expiry."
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

  @doc "Builds the receipt for a committed Chat post."
  def receipt(%__MODULE__{} = approval, signal_id, input) do
    %{
      name: "chat.post",
      status: :committed,
      approval_id: approval.id,
      grant: "chat.post.approved",
      target_id: input["room_id"],
      link_request_id: signal_id,
      input_digest: Base.encode16(approval.input_digest, case: :lower),
      retry_key_digest: input["retry_key"] |> digest() |> Base.encode16(case: :lower)
    }
  end

  defp digest(input), do: :crypto.hash(:sha256, :erlang.term_to_binary(input, [:deterministic]))
end

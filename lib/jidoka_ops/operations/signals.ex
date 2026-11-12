defmodule JidokaOps.Operations.Signals do
  @moduledoc false

  alias Jido.Signal
  alias Jidoka.Ingress
  alias JidokaOps.Principal

  @spec send(Principal.t(), map()) :: {:ok, map()} | {:error, term()}
  def send(
        %Principal{kind: :agent, id: source_agent_id},
        %{target_agent_id: target_agent_id, type: type, data: data} = input
      ) do
    attrs =
      %{source: "jidoka://agents/#{source_agent_id}"}
      |> put_subject(Map.get(input, :subject))

    with {:ok, signal} <- Signal.new(type, data, attrs),
         {:ok, {status, item}} <- Ingress.put(target_agent_id, signal) do
      {:ok,
       %{
         item_id: item.id,
         signal_id: item.signal_id,
         status: Atom.to_string(status),
         target_agent_id: item.agent_id
       }}
    else
      {:error, reason} when is_binary(reason) -> {:error, {:invalid_signal, reason}}
      {:error, _reason} = error -> error
    end
  end

  @spec claim(Principal.t(), map()) :: {:ok, map()} | {:error, term()}
  def claim(%Principal{kind: :agent, id: agent_id}, %{}) do
    case Ingress.claim(agent_id) do
      {:ok, :empty} ->
        {:ok, empty_claim("empty")}

      {:ok, :busy} ->
        {:ok, empty_claim("busy")}

      {:ok, %{claim_id: claim_id, claimed_until: claimed_until, item: item}} ->
        {:ok,
         %{
           claim_id: claim_id,
           claimed_until: DateTime.to_iso8601(claimed_until),
           item_id: item.id,
           signal: item.envelope,
           status: "claimed"
         }}

      {:error, _reason} = error ->
        error
    end
  end

  defp put_subject(attrs, nil), do: attrs
  defp put_subject(attrs, subject), do: Map.put(attrs, :subject, subject)

  defp empty_claim(status) do
    %{
      claim_id: nil,
      claimed_until: nil,
      item_id: nil,
      signal: nil,
      status: status
    }
  end
end

defmodule Jidoka.CheckpointUpgradeTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jido.AI.Reasoning.ReAct
  alias Jidoka.Runtime.CheckpointUpgrade

  @stale <<0::128>>

  test "accepts the current code of a reviewed reasoning Flow and advances the Agent version" do
    snapshot = %{
      format: 1,
      state_format: 1,
      agent: %{vsn: 3},
      references: %{ReAct => @stale, String => @stale}
    }

    assert {:ok, %{snapshot: upgraded}} = CheckpointUpgrade.run(%{snapshot: snapshot}, %{})
    assert upgraded.agent.vsn == 4
    assert upgraded.references[ReAct] == ReAct.module_info(:md5)
    assert upgraded.references[String] == @stale
    assert Map.drop(upgraded, [:agent, :references]) == Map.drop(snapshot, [:agent, :references])
  end

  test "leaves a snapshot unchanged when no reviewed Flow changed" do
    current = %{agent: %{vsn: 1}, references: %{ReAct => ReAct.module_info(:md5)}}
    other = %{agent: %{vsn: 1}, references: %{String => @stale}}

    assert {:error, :no_reviewed_reference_changed} =
             CheckpointUpgrade.run(%{snapshot: current}, %{})

    assert {:error, :no_reviewed_reference_changed} =
             CheckpointUpgrade.run(%{snapshot: other}, %{})

    assert {:error, :invalid_snapshot} = CheckpointUpgrade.run(%{}, %{})
  end
end

defmodule Jidoka.Onboarding.ConversationScript do
  @moduledoc """
  Defines the deterministic turns that lead into the permanent Agent chat.

  Stable message IDs make the script safe to apply again after a partial
  handoff. Add or revise setup copy here without moving workflow authority out
  of `Jidoka.Onboarding`.
  """

  alias Jido.Chat.{Actor, Content, Message}
  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.Snapshot

  @steps [
    {:guide_scan_complete, "onboarding_guide_started", :guide, :system},
    {:owner_model_choice, "onboarding_model_selected", :owner, :user},
    {:guide_model_verified, "onboarding_model_verified", :guide, :system}
  ]

  @spec messages(String.t(), User.t(), Snapshot.t()) :: [Message.t()]
  def messages(room_id, %User{} = owner, %Snapshot{} = snapshot) do
    Enum.map(@steps, fn {step, id, actor, role} ->
      Message.new(%{
        id: id,
        room_id: room_id,
        actor: actor(actor, owner),
        role: role,
        content: [Content.text(text(step, snapshot))],
        metadata: %{"onboarding" => %{"backfilled" => true, "step" => Atom.to_string(step)}}
      })
    end)
  end

  @spec agent_prompt(Snapshot.t()) :: String.t()
  def agent_prompt(%Snapshot{} = snapshot) do
    "You are #{snapshot.agent_name}, the default Jido Agent. " <>
      "You joined the onboarding chat after the owner selected #{snapshot.connection.model}. " <>
      "In one short message, introduce yourself, confirm that your model connection works, " <>
      "and ask what the owner wants help with first."
  end

  defp actor(:guide, _owner),
    do: Actor.new(%{id: "setup-guide", kind: :system, display_name: "Setup guide"})

  defp actor(:owner, owner),
    do: Actor.new(%{id: owner.id, kind: :human, display_name: "You"})

  defp text(:guide_scan_complete, snapshot),
    do: "I checked this system for a model connection for #{snapshot.agent_name}."

  defp text(:owner_model_choice, snapshot), do: "Use #{snapshot.connection.model}."

  defp text(:guide_model_verified, snapshot),
    do: "The model connection works. I am bringing #{snapshot.agent_name} into this room."
end

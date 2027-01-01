defmodule Jidoka.Agents.BuiltinTemplatesTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents
  alias Jidoka.Agents.{Declarations, Definition}
  alias JidokaTest.{BuilderHost, DefinitionFixtures}

  @operator_model "openai:gpt-4o-mini"
  @chosen_model "openai:gpt-5-mini"

  def agents, do: [{"builder", JidokaTest.Agents.BuilderWorkspaceAgent}]

  test "a template waits for a model, then takes the Operator's" do
    BuilderHost.enable!()
    start_supervised!({Declarations, :builtin})

    assert Declarations.module_for("builder") == Jidoka.Agents.Builder
    assert {:ok, []} = Jidoka.list_agent_definitions()

    assert {:error, :agent_not_found} = Agents.get("builder")

    assert {:ok, _operator} = Agents.install_operator("The Operator", @operator_model)
    assert %{definition_version: 1, code_owner: "jidoka"} = builder()
    assert model() == %{"model" => @operator_model}

    restart_declarations!()
    assert %{definition_version: 1} = builder()
  end

  test "the owner's model survives a restart and an Operator change" do
    BuilderHost.enable!()
    assert {:ok, _operator} = Agents.install_operator("The Operator", @operator_model)
    start_supervised!({Declarations, :builtin})
    assert model() == %{"model" => @operator_model}

    assert {:ok, %{definition_version: 2}} =
             Jidoka.configure_template_model("builder", @chosen_model, :high)

    chosen = %{"model" => @chosen_model, "options" => %{"reasoning_effort" => "high"}}
    assert model() == chosen

    assert {:ok, _operator} = Jidoka.configure_operator_model("openai:gpt-5", :low)
    restart_declarations!()

    assert %{definition_version: 2} = builder()
    assert model() == chosen
  end

  test "the owner can choose a model before the Operator exists" do
    BuilderHost.enable!()
    start_supervised!({Declarations, :builtin})

    assert {:ok, %{definition_version: 1}} =
             Jidoka.configure_template_model("builder", @chosen_model, :low)

    assert {:error, :invalid_model_configuration} =
             Jidoka.configure_template_model("builder", @chosen_model, :loud)

    assert {:error, _reason} = Jidoka.configure_template_model("builder", "no model", :low)
    assert %{definition_version: 1} = builder()
  end

  test "a disabled template saves nothing and keeps its ID reserved" do
    start_supervised!({Declarations, :builtin})
    assert {:ok, _operator} = Agents.install_operator("The Operator", @operator_model)

    assert builder() == nil
    assert Declarations.module_for("builder") == nil

    assert {:error, :code_agent_not_declared} =
             Jidoka.configure_template_model("builder", @chosen_model, :low)

    assert {:error, :reserved_agent} =
             Jidoka.create_agent(DefinitionFixtures.document("builder", "Builder"))

    assert {:stop, {:invalid_agent_declaration, "builder", :reserved_agent}} =
             Declarations.init({__MODULE__, :fixture})
  end

  test "the owner cannot edit a declared template as a document" do
    BuilderHost.enable!()
    start_supervised!({Declarations, :builtin})
    assert {:ok, _builder} = Jidoka.configure_template_model("builder", @chosen_model, :low)

    assert {:error, :reserved_agent} =
             Jidoka.revise_agent("builder", DefinitionFixtures.document("builder", "Mine"),
               expected_stream_version: 1
             )
  end

  test "the standalone supervisor declares templates only with the runtime" do
    host = {__MODULE__, :fixture}
    refute {Declarations, :builtin} in Jidoka.Supervisor.children()
    assert {Declarations, host} in Jidoka.Supervisor.children(host_declarations: host)

    previous = Application.get_env(:jidoka, :jido_enabled)
    Application.put_env(:jidoka, :jido_enabled, true)
    on_exit(fn -> Application.put_env(:jidoka, :jido_enabled, previous) end)

    assert {Declarations, :builtin} in Jidoka.Supervisor.children()
    refute {Declarations, :builtin} in Jidoka.Supervisor.children(host_declarations: host)
  end

  defp builder do
    assert {:ok, definitions} = Jidoka.list_agent_definitions()
    Enum.find(definitions, &(&1.id == "builder"))
  end

  defp model do
    assert {:ok, revision} = Agents.get("builder")
    Definition.model_config(revision.document)
  end

  defp restart_declarations! do
    :ok = stop_supervised(Declarations)
    start_supervised!({Declarations, :builtin})
  end
end

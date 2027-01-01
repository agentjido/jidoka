defmodule Jidoka.Agents.BuilderWorkspaceTest do
  use Jidoka.StorageCase, async: false

  alias Jido.AgentServer
  alias Jidoka.Realm
  alias JidokaTest.BuilderHost

  setup do
    BuilderHost.start!()
    %{realm: create_realm!("hello")}
  end

  test "an instance reads through the Realm saved in its state", %{realm: realm} do
    instance = create!("builder-workspace", "read:1", realm)
    other = create!("builder-workspace", "read:2", create_realm!("other"))

    assert {:ok, %{status: :committed, reply: %{data: %{path: "note.txt", content: "hello"}}}} =
             read(instance)

    assert {:ok, %{status: :committed, reply: %{data: %{content: "other"}}}} = read(other)

    restart_jido!()

    assert {:ok, %{status: :committed, reply: %{data: %{content: "hello"}}}} = read(instance)
  end

  test "the Realm is part of the instance binding", %{realm: realm} do
    instance = create!("builder-workspace", "bound:1", realm)
    assert ^instance = create!("builder-workspace", "bound:1", realm)

    assert {:error, :instance_conflict} =
             Jidoka.create_agent_instance("builder-workspace", "bound:1",
               definition_version: 1,
               state: %{workspace: %{realm_id: create_realm!("other")}}
             )
  end

  test "an instance without a Realm, or with an archived Realm, cannot read", %{realm: realm} do
    assert {:ok, bare} =
             Jidoka.create_agent_instance("builder-workspace", "bare:1", definition_version: 1)

    assert {:ok, %{status: :failed, error: %{details: %{reason: :builder_realm_required}}}} =
             read(bare)

    instance = create!("builder-workspace", "archived:1", realm)
    assert {:ok, %{status: :committed}} = read(instance)
    assert {:ok, %{archived: true}} = Jidoka.archive_realm(realm)

    assert {:ok, %{status: :failed, error: %{details: %{reason: :realm_archived}}}} =
             read(instance)
  end

  test "the built-in Builder template binds an instance to a Realm", %{realm: realm} do
    assert {:ok, definitions} = Jidoka.list_agent_definitions()

    assert %{definition_version: 1, code_owner: "jidoka"} =
             Enum.find(definitions, &(&1.id == "builder"))

    assert %{code_owner: "fixture"} = Enum.find(definitions, &(&1.id == "builder-workspace"))

    assert %{agent_id: "instance:builder:1", definition_id: "builder"} =
             create!("builder", "builder:1", realm)
  end

  test "an instance finds, creates and edits files in its Realm", %{realm: realm} do
    instance = create!("builder-workspace", "files:1", realm)

    assert %{paths: ["note.txt"], truncated: false} = call!(instance, "glob", %{pattern: "*.txt"})

    assert %{matches: [%{path: "note.txt", line: 1, text: "hello"}]} =
             call!(instance, "grep", %{query: "ell"})

    assert %{path: "lib/a.ex"} = call!(instance, "write", %{path: "lib/a.ex", content: "one\n"})
    assert {:ok, %{status: :failed}} = call(instance, "write", %{path: "lib/a.ex", content: "x"})

    %{revision: revision} = call!(instance, "read", %{path: "lib/a.ex"})
    edit = %{path: "lib/a.ex", revision: revision, old_text: "one", new_text: "two"}
    assert %{path: "lib/a.ex"} = call!(instance, "edit", edit)
    assert %{content: "two\n"} = call!(instance, "read", %{path: "lib/a.ex"})

    # The revision is from before the edit, so the same edit cannot apply twice.
    assert {:ok, %{status: :failed}} = call(instance, "edit", edit)
    assert %{content: "two\n"} = call!(instance, "read", %{path: "lib/a.ex"})
  end

  test "commands are refused until the host configures a runner", %{realm: realm} do
    instance = create!("builder-workspace", "guest:1", realm)

    assert {:ok, %{status: :failed, error: %{details: %{reason: :builder_runner_not_configured}}}} =
             call(instance, "bash", %{command: "ls"})
  end

  test "an instance runs a command and a named check in the host's runner", %{realm: realm} do
    BuilderHost.configure_guest!({:succeeded, 0, "2 tests, 0 failures"}, %{
      "test" => %{command: "mix test"}
    })

    instance = create!("builder-workspace", "guest:2", realm)

    assert %{status: :succeeded, exit_code: 0, output: "2 tests, 0 failures"} =
             call!(instance, "bash", %{command: "ls -la", cwd: "."})

    assert_received {:guest_run, %{kind: :bash, command: "ls -la", cwd: "."}}

    assert %{status: :succeeded, check: "test"} = call!(instance, "run_check", %{name: "test"})
    assert_received {:guest_run, %{kind: :check, command: "mix test"}}

    # A model cannot run a check that the host did not name.
    assert {:ok, %{status: :failed}} = call(instance, "run_check", %{name: "deploy"})
    refute_received {:guest_run, _request}

    # The files are still there, and the file tools still work.
    assert %{content: "hello"} = call!(instance, "read", %{path: "note.txt"})
  end

  test "a rule can forbid commands for one instance", %{realm: realm} do
    BuilderHost.configure_guest!({:succeeded, 0, "ok"}, %{"test" => %{command: "mix test"}})

    assert {:ok, instance} =
             Jidoka.create_agent_instance("builder-workspace", "guest:3",
               definition_version: 1,
               state: %{
                 workspace: %{
                   realm_id: realm,
                   rules: [%{name: "no-shell", answer: "deny", tool: "bash"}]
                 }
               }
             )

    assert {:ok, %{status: :failed, error: %{details: %{reason: {:denied_by_rule, "no-shell"}}}}} =
             call(instance, "bash", %{command: "ls"})

    refute_received {:guest_run, _request}
    assert %{status: :succeeded} = call!(instance, "run_check", %{name: "test"})
  end

  test "rules narrow what an instance may change", %{realm: realm} do
    rules = [
      %{name: "source", answer: "allow", path: "lib/**"},
      %{name: "elsewhere", answer: "deny", tool: "write"}
    ]

    assert {:ok, instance} =
             Jidoka.create_agent_instance("builder-workspace", "rules:1",
               definition_version: 1,
               state: %{workspace: %{realm_id: realm, rules: rules}}
             )

    assert %{path: "lib/a.ex"} = call!(instance, "write", %{path: "lib/a.ex", content: "ok"})

    assert {:ok, %{status: :failed, error: %{details: %{reason: {:denied_by_rule, "elsewhere"}}}}} =
             call(instance, "write", %{path: "config/a.exs", content: "no"})

    assert {:ok,
            %{status: :failed, error: %{details: %{reason: {:denied_by_rule, "git-internals"}}}}} =
             call(instance, "write", %{path: ".git/hooks/pre-commit", content: "no"})

    assert {:ok, %{status: :failed}} = call(instance, "read", %{path: "config/a.exs"})

    assert {:error, _invalid} =
             Jidoka.create_agent_instance("builder-workspace", "rules:2",
               definition_version: 1,
               state: %{workspace: %{realm_id: realm, rules: [%{name: "x", answer: "maybe"}]}}
             )
  end

  defp create!(definition, key, realm) do
    assert {:ok, instance} =
             Jidoka.create_agent_instance(definition, key,
               definition_version: 1,
               state: %{workspace: %{realm_id: realm}}
             )

    instance
  end

  defp create_realm!(content) do
    id = "realm-#{Ecto.UUID.generate()}"
    root = Path.expand(Path.join([Application.fetch_env!(:jidoka, :data_root), "realms", id]))
    on_exit(fn -> File.rm_rf!(root) end)

    assert {:ok, _} = Jidoka.create_realm(id)
    assert {:ok, handle} = Realm.open(id)
    assert :ok = Realm.write(handle, "/note.txt", content)
    assert :ok = Realm.close(handle)
    id
  end

  defp read(instance), do: call(instance, "read", %{path: "note.txt"})

  defp call!(instance, tool, params) do
    assert {:ok, %{status: :committed, reply: %{data: data}}} = call(instance, tool, params)
    data
  end

  # Activate the saved instance and send the Signal to its own route. A
  # headless run would need a text reply, which a file tool does not return.
  defp call(instance, tool, params) do
    assert {:ok, pid} = Jido.activate_agent(Jidoka.Jido, instance.address)
    assert :ok = AgentServer.await_ready(pid)

    AgentServer.call(
      pid,
      Jido.Signal.new!("fixture.builder." <> tool, params, source: "/fixture")
    )
  end
end

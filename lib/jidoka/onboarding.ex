defmodule Jidoka.Onboarding do
  use Boundary, deps: [Jidoka.{Accounts, Agents, Authentication, Inference, Settings, Storage}]

  @moduledoc "Verifies first-run access and installs the configured Operator."

  alias Jidoka.{Accounts, Agents, Authentication, Inference, Settings, Storage}
  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.Access

  @completion_key "onboarding.completed"
  @name_key "onboarding.operator_name"
  @default_name "Jido"

  @doc "Reads the current onboarding state."
  def status(user) do
    with {:ok, completed?} <- completion_value(),
         {:ok, owner} <- Accounts.owner() do
      caller = owner_caller(user, owner)

      {:ok,
       %{
         completed?: completed?,
         owner?: not is_nil(caller),
         owner_registered?: not is_nil(owner),
         can_scan?: decision(:scan, completed?, owner, caller) == :allow,
         default_name: draft_name(caller),
         agent_id: entry_agent_id(completed?)
       }}
    end
  end

  @doc "Decides whether the browser can enter the requested page."
  def access(surface, user) do
    with {:ok, completed?} <- completion_value(),
         {:ok, owner} <- Accounts.owner() do
      decision(surface, completed?, owner, owner_caller(user, owner))
    else
      {:error, _reason} -> {:deny, :access_denied}
    end
  end

  @doc "Finds available inference models for onboarding."
  def scan(user, opts) do
    with :ok <- authorize(:scan, user) do
      assessment = Inference.scan(Keyword.put(opts, :model_filter, &text_candidate?/1))

      {:ok,
       %{
         models:
           Enum.map(assessment.models, &Map.take(&1, [:id, :provider, :provider_name, :source])),
         recommended_model: assessment.recommendation && assessment.recommendation.model
       }}
    end
  end

  @doc "Lists the options for selecting a model during onboarding."
  def providers(user) do
    with :ok <- authorize(:owner_mutation, user) do
      {:ok, Inference.provider_statuses()}
    end
  end

  @doc "Saves the provider credential supplied during onboarding."
  def put_credential(user, provider, key) do
    with :ok <- authorize(:owner_mutation, user) do
      Inference.put_provider_credential(provider, key)
    end
  end

  @doc "Saves the Operator name that the owner chose before setup is finished."
  def put_name(user, name) do
    with :ok <- authorize(:owner_mutation, user),
         {:ok, name} <- normalize_agent_name(name),
         :ok <- Settings.put(@name_key, name, updated_by: user.id) do
      {:ok, name}
    end
  end

  @doc "Claims the local owner during first use."
  def claim_local_owner(name, email) do
    with :ok <- authorize(:local_registration, nil),
         {:ok, name} <- normalize_owner_name(name),
         {:ok, email} <- normalize_owner_email(email) do
      Accounts.claim_local_owner(name, email)
    end
  end

  @doc "Saves the selected Operator setup and marks onboarding complete."
  def finish(user, name, model, opts) do
    case :global.trans({{__MODULE__, :finish}, self()}, fn ->
           finish_locked(user, name, model, opts)
         end) do
      :aborted -> {:error, :setup_unavailable}
      result -> result
    end
  end

  defp finish_locked(user, name, model, opts) do
    with {:ok, owner} <- Accounts.owner(),
         %User{} <- owner_caller(user, owner),
         {:ok, completed?} <- completion_value() do
      if completed? do
        completed_operator()
      else
        verify_setup(owner.id, name, model, opts)
      end
    else
      nil -> {:error, :owner_required}
      {:error, _reason} = error -> error
    end
  end

  defp verify_setup(owner_id, name, model, opts) do
    with {:ok, name} <- normalize_agent_name(name),
         {:ok, model} <- normalize_model(model),
         :ok <- Inference.verify(model, opts) do
      save_setup(owner_id, name, model)
    end
  end

  defp save_setup(owner_id, name, model) do
    repo = Storage.repo()

    repo.transact(fn ->
      with {:ok, false} <- completion_value(),
           {:ok, revision} <- Agents.install_operator(name, model),
           :ok <- Settings.put(@completion_key, true, updated_by: owner_id) do
        {:ok, %{agent_id: revision.id}}
      else
        {:ok, true} -> completed_operator()
        {:error, _reason} = error -> error
      end
    end)
  rescue
    _error in [DBConnection.ConnectionError, Ecto.QueryError] -> {:error, :setup_unavailable}
  end

  defp completed_operator do
    case Agents.operator() do
      {:ok, revision} -> {:ok, %{agent_id: revision.id}}
      {:error, :agent_not_found} -> {:error, :already_complete}
      {:error, _reason} = error -> error
    end
  end

  defp draft_name(nil), do: @default_name

  defp draft_name(_owner) do
    case Settings.resolve(@name_key, default: @default_name) do
      {:ok, name} when is_binary(name) and name != "" -> name
      _other -> @default_name
    end
  end

  defp entry_agent_id(true) do
    case completed_operator() do
      {:ok, %{agent_id: id}} -> id
      {:error, _reason} -> nil
    end
  end

  defp entry_agent_id(false), do: nil

  defp completion_value do
    case Settings.resolve(@completion_key, default: false) do
      {:ok, value} when is_boolean(value) -> {:ok, value}
      {:ok, _invalid} -> {:error, :settings_storage_error}
      {:error, _reason} = error -> error
    end
  end

  defp decision(surface, completed?, owner, caller) do
    Access.decide(surface, completed?, not is_nil(owner), caller, Authentication.profile())
  end

  defp authorize(surface, user) do
    case access(surface, user) do
      :allow -> :ok
      {:deny, reason} -> {:error, reason}
    end
  end

  defp owner_caller(%User{id: id, node_owner: true}, %User{id: id} = owner), do: owner
  defp owner_caller(_user, _owner), do: nil

  defp text_candidate?(%{execution: %{text: supported}}) when is_boolean(supported), do: supported

  defp text_candidate?(%{execution: execution, capabilities: capabilities}) do
    Map.get(capabilities, :chat) != false and
      not Enum.any?(execution, fn {_operation, supported} -> supported == true end)
  end

  defp normalize_agent_name(name) when is_binary(name) do
    if String.valid?(name) do
      case String.trim(name) do
        "" -> {:ok, @default_name}
        value when byte_size(value) <= 200 -> {:ok, value}
        _value -> {:error, :invalid_agent_name}
      end
    else
      {:error, :invalid_agent_name}
    end
  end

  defp normalize_agent_name(_name), do: {:error, :invalid_agent_name}

  defp normalize_model(model) when is_binary(model) and byte_size(model) in 1..255 do
    if String.valid?(model), do: Inference.canonical_model(model), else: {:error, :invalid_model}
  end

  defp normalize_model(_model), do: {:error, :invalid_model}

  defp normalize_owner_name(name) when is_binary(name) do
    case String.trim(name) do
      value when value != "" and byte_size(value) <= 200 -> {:ok, value}
      _value -> {:error, :invalid_owner_name}
    end
  end

  defp normalize_owner_name(_name), do: {:error, :invalid_owner_name}

  defp normalize_owner_email(email) when is_binary(email) do
    email = email |> String.trim() |> String.downcase()

    if byte_size(email) <= 320 and Regex.match?(~r/\A[^\s@]+@[^\s@]+\.[^\s@]+\z/, email),
      do: {:ok, email},
      else: {:error, :invalid_owner_email}
  end

  defp normalize_owner_email(_email), do: {:error, :invalid_owner_email}
end

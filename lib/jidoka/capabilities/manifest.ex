defmodule Jidoka.Capabilities.Manifest do
  @moduledoc """
  Typed operator metadata for one trusted Catalog entry.

  A manifest describes trusted code. It does not authorize an Agent to use the
  entry. Agent assignment keeps its own fixed kind policy.
  """

  alias Jido.Agent
  alias Jidoka.Capabilities.Skill

  @assignable_kinds [:action, :flow, :plugin, :profile, :skill]
  @module_kinds [:action, :agent, :flow, :plugin, :profile]
  @kinds [:action, :agent, :atom, :flow, :plugin, :profile, :schema, :skill]
  @enforce_keys [
    :id,
    :vsn,
    :kind,
    :target,
    :label,
    :description,
    :input_schema,
    :output_schema,
    :tags,
    :requirements
  ]
  defstruct @enforce_keys

  @type requirement :: {:module, module()} | {:application, atom()} | {:path, String.t()}
  @type t :: %__MODULE__{
          id: String.t(),
          vsn: pos_integer(),
          kind: atom(),
          target: term(),
          label: String.t(),
          description: String.t() | nil,
          input_schema: map() | nil,
          output_schema: map() | nil,
          tags: [String.t()],
          requirements: [requirement()]
        }

  @doc "Builds one typed manifest from a trusted Catalog entry."
  @spec new(Jido.Catalog.key(), {atom(), term()}, keyword()) :: {:ok, t()} | {:error, term()}
  def new(reference, entry, opts \\ [])

  def new({id, vsn} = reference, {kind, target}, opts)
      when kind in @kinds and is_list(opts) do
    with {:ok, ^reference} <- Jido.Catalog.validate_reference(reference),
         true <- Keyword.keyword?(opts) and Keyword.keys(opts) -- [:requirements, :tags] == [],
         {:ok, details} <- details(kind, target, id),
         {:ok, tags} <- tags(Keyword.get(opts, :tags, default_tags(kind, target))),
         {:ok, requirements} <-
           requirements(Keyword.get(opts, :requirements, default_requirements(kind, target))),
         {:ok, input_schema} <- json_schema(details.input_schema),
         {:ok, output_schema} <- json_schema(details.output_schema) do
      {:ok,
       %__MODULE__{
         id: id,
         vsn: vsn,
         kind: kind,
         target: target,
         label: details.label,
         description: details.description,
         input_schema: input_schema,
         output_schema: output_schema,
         tags: tags,
         requirements: requirements
       }}
    else
      false -> {:error, {:invalid_capability_manifest, reference, :options}}
      {:error, reason} -> {:error, {:invalid_capability_manifest, reference, reason}}
      _other -> {:error, {:invalid_capability_manifest, reference, :reference}}
    end
  end

  def new(reference, _entry, _opts),
    do: {:error, {:invalid_capability_manifest, reference, :entry}}

  @doc "Validates one existing manifest."
  @spec validate(t()) :: {:ok, t()} | {:error, term()}
  def validate(%__MODULE__{} = manifest) do
    new(
      {manifest.id, manifest.vsn},
      {manifest.kind, manifest.target},
      requirements: manifest.requirements,
      tags: manifest.tags
    )
    |> case do
      {:ok, validated} ->
        if comparable(validated) == comparable(manifest),
          do: {:ok, manifest},
          else: {:error, {:invalid_capability_manifest, {manifest.id, manifest.vsn}, :metadata}}

      {:error, _reason} = error ->
        error
    end
  end

  def validate(_manifest), do: {:error, {:invalid_capability_manifest, nil, :manifest}}

  @doc "Returns the executable Catalog entry without public metadata."
  @spec entry(t()) :: {atom(), term()}
  def entry(%__MODULE__{kind: kind, target: target}), do: {kind, target}

  @doc "Returns true only for kinds allowed by the Agent assignment policy."
  @spec assignable_to_agent?(t()) :: boolean()
  def assignable_to_agent?(%__MODULE__{kind: kind}), do: kind in @assignable_kinds

  @doc "Checks current dependency availability."
  @spec readiness(t()) :: map()
  def readiness(%__MODULE__{} = manifest) do
    reasons = Enum.flat_map(manifest.requirements, &unavailable_reason/1)

    %{
      "available" => reasons == [],
      "status" => if(reasons == [], do: "ready", else: "unavailable"),
      "reasons" => reasons
    }
  end

  @doc "Returns JSON-safe operator metadata without executable targets."
  @spec public(t()) :: map()
  def public(%__MODULE__{} = manifest) do
    %{
      "id" => manifest.id,
      "vsn" => manifest.vsn,
      "key" => %{"id" => manifest.id, "vsn" => manifest.vsn},
      "kind" => Atom.to_string(manifest.kind),
      "label" => manifest.label,
      "name" => manifest.label,
      "description" => manifest.description,
      "tags" => manifest.tags,
      "input_schema" => manifest.input_schema,
      "output_schema" => manifest.output_schema,
      "assignable_to_agent" => assignable_to_agent?(manifest),
      "readiness" => readiness(manifest)
    }
  end

  defp details(kind, target, id) when kind in [:action, :flow] do
    with true <- is_atom(target) and function_exported?(target, :authoring_contract, 0),
         contract when is_map(contract) <- target.authoring_contract(),
         label when is_binary(label) and label != "" <- Map.get(contract, "name"),
         description when is_binary(description) or is_nil(description) <-
           Map.get(contract, "description"),
         input when is_map(input) or is_nil(input) <- Map.get(contract, "input_schema"),
         output when is_map(output) or is_nil(output) <- Map.get(contract, "output_schema") do
      {:ok, %{label: label, description: description, input_schema: input, output_schema: output}}
    else
      _other -> {:error, {:invalid_manifest_metadata, id}}
    end
  rescue
    _error -> {:error, {:invalid_manifest_metadata, id}}
  end

  defp details(:agent, target, id) do
    with true <- is_atom(target) and function_exported?(target, :definition, 0),
         %Agent{} = definition <- target.definition(),
         {:ok, output_schema} <- zoi_schema(Agent.schema(definition)) do
      {:ok,
       %{
         label: definition.name,
         description: definition.description,
         input_schema: nil,
         output_schema: output_schema
       }}
    else
      _other -> {:error, {:invalid_manifest_metadata, id}}
    end
  rescue
    _error -> {:error, {:invalid_manifest_metadata, id}}
  end

  defp details(:profile, target, id) do
    with true <- is_atom(target),
         true <- function_exported?(target, :name, 0),
         true <- function_exported?(target, :description, 0),
         label when is_binary(label) and label != "" <- target.name(),
         description when is_binary(description) <- target.description() do
      {:ok, %{label: label, description: description, input_schema: nil, output_schema: nil}}
    else
      _other -> {:error, {:invalid_manifest_metadata, id}}
    end
  rescue
    _error -> {:error, {:invalid_manifest_metadata, id}}
  end

  defp details(:skill, %Skill{name: label, description: description}, _id) do
    {:ok, %{label: label, description: description, input_schema: nil, output_schema: nil}}
  end

  defp details(:schema, target, id) do
    with {:ok, output_schema} <- zoi_schema(target) do
      {:ok,
       %{
         label: display_name(id),
         description: "Reusable data schema.",
         input_schema: nil,
         output_schema: output_schema
       }}
    end
  end

  defp details(_kind, target, id) do
    {:ok,
     %{
       label: callback(target, :name) || display_name(id),
       description: callback(target, :description),
       input_schema: nil,
       output_schema: nil
     }}
  end

  defp default_requirements(kind, target) when kind in @module_kinds,
    do: [{:module, target}]

  defp default_requirements(:skill, %Skill{name: name}),
    do: [{:path, Path.join([Skill.root(), name, "SKILL.md"])}]

  defp default_requirements(_kind, _target), do: []

  defp default_tags(:agent, target) do
    tags = ["agent"]

    if ai_agent_definition?(target),
      do: tags ++ ["ai"],
      else: tags
  end

  defp default_tags(kind, _target), do: [Atom.to_string(kind)]

  defp ai_agent_definition?(target) do
    with true <- is_atom(target) and function_exported?(target, :definition, 0),
         %Agent{plugins: plugins} <- target.definition() do
      Enum.any?(plugins, &(&1.provider == Jido.AI.Agent.Plugin))
    else
      _other -> false
    end
  rescue
    _error -> false
  end

  defp requirements(values) when is_list(values) do
    cond do
      List.improper?(values) -> {:error, :requirements}
      Enum.all?(values, &valid_requirement?/1) -> {:ok, Enum.uniq(values)}
      true -> {:error, :requirements}
    end
  end

  defp requirements(_values), do: {:error, :requirements}

  defp valid_requirement?({:module, module}), do: valid_atom?(module)
  defp valid_requirement?({:application, application}), do: valid_atom?(application)
  defp valid_requirement?({:path, path}), do: is_binary(path) and path != ""
  defp valid_requirement?(_requirement), do: false

  defp unavailable_reason({:module, module}) do
    case Code.ensure_loaded(module) do
      {:module, ^module} -> []
      {:error, _reason} -> [reason("module_unavailable", inspect(module))]
    end
  end

  defp unavailable_reason({:application, application}) do
    if Application.spec(application),
      do: [],
      else: [reason("application_unavailable", Atom.to_string(application))]
  end

  defp unavailable_reason({:path, path}) do
    if File.regular?(path), do: [], else: [reason("file_unavailable", Path.basename(path))]
  end

  defp reason(code, dependency), do: %{"code" => code, "dependency" => dependency}

  defp tags(values) when is_list(values) do
    if not List.improper?(values) and
         Enum.all?(values, &(is_binary(&1) and &1 != "" and byte_size(&1) <= 64)),
       do: {:ok, Enum.uniq(values)},
       else: {:error, :tags}
  end

  defp tags(_values), do: {:error, :tags}

  defp json_schema(nil), do: {:ok, nil}

  defp json_schema(value) when is_map(value) do
    with {:ok, json} <- Jason.encode(value), do: Jason.decode(json)
  end

  defp zoi_schema(target) do
    with true <- not is_nil(Zoi.Type.impl_for(target)),
         schema when is_map(schema) <- Zoi.to_json_schema(target),
         {:ok, schema} <- json_schema(schema) do
      {:ok, schema}
    else
      _other -> {:error, :schema}
    end
  rescue
    _error -> {:error, :schema}
  end

  defp callback(module, callback) when is_atom(module) do
    if function_exported?(module, callback, 0) do
      case apply(module, callback, []) do
        value when is_binary(value) and value != "" -> value
        _value -> nil
      end
    end
  rescue
    _error -> nil
  end

  defp callback(_target, _callback), do: nil

  defp display_name(id) do
    id
    |> String.split(["/", "."])
    |> List.last()
    |> String.replace(["-", "_"], " ")
  end

  defp comparable(manifest), do: Map.from_struct(manifest)
  defp valid_atom?(value), do: is_atom(value) and value not in [nil, true, false]
end

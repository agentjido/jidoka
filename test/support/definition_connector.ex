defmodule JidokaTest.DefinitionConnector do
  @moduledoc false

  use Jido.Connect

  integration do
    id :authoring_fixture
    name "Authoring fixture"
    category(:test)
  end

  catalog do
    package(:jido_connect)
    metadata %{version: "1.0.0"}
  end

  auth do
    api_key :user do
      default?(true)
      owner(:app_user)
      subject :user
      label("API key")
      credential_fields([:api_key])
      lease_fields([:api_key])
      scopes(["read"])
      default_scopes(["read"])
    end
  end

  actions do
    action :get_item do
      id "fixture.item.get"
      resource :item
      verb(:get)
      data_classification(:workspace_metadata)
      label("Get item")
      description "Get one item."
      handler(JidokaTest.DefinitionConnector)
      effect(:read)

      access do
        auth(:user)
        scopes(["read"])
      end

      input do
        field :id, :string, required?: true
      end

      output do
        field :id, :string, required?: true
      end
    end
  end

  def run(input, _context), do: {:ok, input}
end

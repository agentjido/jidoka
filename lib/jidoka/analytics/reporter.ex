defmodule Jidoka.Analytics.Reporter do
  @moduledoc "Contract for a destination that receives validated analytics events."

  alias Jidoka.Analytics.Event

  @callback report(Event.t()) :: :ok | {:error, term()}
end

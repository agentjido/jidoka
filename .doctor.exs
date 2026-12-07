# Doctor counts the quoted definition in defsignal/2 as a function named unquote/1.
ignored = [JidokaLink.Facade]

# The Server artifact compiles out the DuckDB implementation.
ignored =
  if Mix.target() == :server or (Mix.target() == :host and Mix.env() == :dev),
    do: [Jidoka.Storage.TurnHistory.DuckDB | ignored],
    else: ignored

%Doctor.Config{ignore_modules: ignored}

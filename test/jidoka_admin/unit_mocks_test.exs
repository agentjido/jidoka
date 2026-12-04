# Register the shared Admin mocks in one file. Concurrent Mimic.copy/1 calls
# can overwrite ExUnit's suite-end callbacks that restore coverage data.
for dependency <- [
      Jidoka,
      Jidoka.Accounts,
      Jidoka.Agents,
      Jidoka.Chat,
      Jidoka.Inference,
      Jidoka.Onboarding,
      Jidoka.Realm,
      Jidoka.Runtime,
      Jidoka.Settings,
      Jidoka.Storage,
      Jidoka.System,
      JidokaLink,
      JidokaWeb.Endpoint,
      LLMDB
    ],
    do: Mimic.copy(dependency)

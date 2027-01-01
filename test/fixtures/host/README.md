# Embedded Jidoka host

Pickle is a small Mix application that embeds Jidoka. It checks that a host
can install, upgrade, roll back and remove Jidoka without losing its own
data. It also tests database sandbox ownership and restores an agent from
saved Ash state.

Pickle uses the local Jidoka source, dependencies and lockfile. It compiles
into `_build/embedded`. The root test suite skips this separate application.
Use a fresh consumer to check installation from Hex.

## Run the tests

Use a disposable local PostgreSQL server. The tests run migrations in both
directions. The [test configuration](config/config.exs) expects the local
`postgres` user with password `postgres` and permission to create databases
and install the `citext` extension.

From the Jidoka repository root, run the following commands.

```sh
MIX_ENV=test mix deps.get --check-locked
cd test/fixtures/host
export MIX_ENV=test
mix test
PICKLE_MODE=dedicated MIX_TEST_PARTITION=_dedicated mix test
```

The default mode shares the host Repo. Dedicated mode uses a separate
Jidoka Repo in the same database. The partition suffix gives each mode
its own test database so the modes can run independently.

## Test a separate schema

Start in this directory with `MIX_ENV=test`. Prepare the schema before
the first run. Jidoka uses the `jidoka` schema and the host uses `public`.

```sh
export PICKLE_MODE=schema MIX_TEST_PARTITION=_schema
mix ecto.create
PGPASSWORD=postgres psql -h localhost -U postgres -d jidoka_pickle_test_schema -v ON_ERROR_STOP=1 \
  -c 'CREATE SCHEMA IF NOT EXISTS jidoka' -c 'CREATE EXTENSION IF NOT EXISTS citext WITH SCHEMA public'
mix test
unset PICKLE_MODE MIX_TEST_PARTITION
```

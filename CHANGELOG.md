# Changelog

## [1.0.0]

Jidoka 1.0 introduces a Phoenix application for Jido v3 Agent authoring,
Chat, and Link. A host application can supervise the Jidoka runtime,
mount its routes, and apply versioned migrations to a separate PostgreSQL
database.

The 1.0 public API and schema replace the 0.x API and schema. Follow the
[Phoenix installation guide](docs/operations/embedded.md) and start with a
fresh Jidoka database when you move from 0.x.

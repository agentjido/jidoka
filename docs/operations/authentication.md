# Authentication profiles

Jidoka has one user resource and two compile-selected authentication profiles.
The Desktop and Server releases do not share web routes or strategy names.

## Current first version

Both profiles use an AshAuthentication password strategy and browser sessions.
Registration writes a fixed `owner` account slot. A unique database index makes
the application single-user even if two registration requests run at the same
time.

The profiles use these paths:

| Artifact | Strategy | Sign in | Registration | Auth callback prefix |
| --- | --- | --- | --- | --- |
| Desktop | `desktop_password` | `/desktop/sign-in` | `/desktop/register` | `/desktop/auth` |
| Hosted | `hosted_password` | `/hosted/sign-in` | `/hosted/register` | `/hosted/auth` |

All workbench and settings LiveViews require an authenticated session. Jidoka
stores every issued session token and requires the token to exist in the token
table.

The MCP endpoint uses separate bearer tokens. `Jidoka.Authentication.MCP`
issues and revokes these tokens. A valid MCP token must:

- resolve to the stored `owner` user;
- remain present in `jidoka_auth_tokens`;
- have the `mcp:catalog:read` scope;
- name the compile-selected Desktop or hosted profile.

Send the token only in `Authorization: Bearer <token>`. Jidoka does not accept
MCP tokens in a query parameter. Missing, invalid, expired, wrong-scope, and
revoked tokens all receive the same HTTP 401 response. The MCP handler receives
the authenticated `Jidoka.Accounts.Scope`. It still publishes only catalog
list, search, and detail tools.

The token signing key is derived from the Phoenix `SECRET_KEY_BASE` with a
separate HMAC context. Desktop already generates this secret in its private
data directory. A hosted release must supply it through its normal secret
configuration.

## Planned separation

Keep the shared `Jidoka.Accounts.User`, `Jidoka.Accounts.Token`, and
`Jidoka.Accounts.Scope` contracts. Change each profile independently:

- Desktop can replace `desktop_password` with a local bootstrap token that the
  menu application creates and opens in the browser. Its policy can trust only
  a loopback-bound service and the local owner account.
- Hosted can replace `hosted_password` with OIDC, magic link, passkey, or
  another remote strategy. Its policy must fail closed and can later add
  tenant, role, and Actor access checks.
- API authentication stays separate from browser authentication. The current
  MCP principal is the single stored `owner` user. Its current access policy is
  the exact `mcp:catalog:read` bearer scope for the compiled profile.

Do not branch on the storage adapter inside controllers or LiveViews. Add the
new behavior to `Jidoka.Authentication.Desktop` or
`Jidoka.Authentication.Hosted`, then compile the correct profile into its
artifact.

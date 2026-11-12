# Authentication profiles

Jidoka has one user resource and two compile-selected authentication profiles.
The Desktop and Server releases share web routes. They do not share strategy
names.

## Current first version

Both profiles use an AshAuthentication password strategy and browser sessions.
Registration marks the first principal as the `node_owner`. A partial unique
database index prevents two node owners even if two registration requests run
at the same time. Desktop uses the node owner as its only user. This is an
application rule, not a database rule that prevents other users. Hosted can add
other users later.

The global `onboarding.completed` setting gates the product. Before setup completes, Jidoka
allows only onboarding, registration, sign-in, sign-out, authentication
callbacks, required static assets, and development diagnostics. Protected
LiveViews redirect to `/onboarding`. MCP returns `setup_required` and does not
disclose owner data. Registration closes as soon as the owner exists.

Desktop permits the unauthenticated system scan because the packaged service is
bound to loopback. Hosted deployments require an authenticated owner before the
scan. The current hosted registration flow does not prove that the first
claimant is an operator. Deploy a hosted instance only behind an operator-owned
access control until a separate bootstrap proof is available.

The profiles use these paths:

| Artifact | Strategy | Sign in | Registration | Auth callback prefix |
| --- | --- | --- | --- | --- |
| Desktop | `desktop_password` | `/sign-in` | `/register` | `/auth` |
| Hosted | `hosted_password` | `/sign-in` | `/register` | `/auth` |

All workbench and settings LiveViews require both an authenticated session and
complete global onboarding. Jidoka stores every issued session token and
requires the token to exist in the token table.

The MCP endpoint uses separate bearer tokens. `JidokaOps.MCP.Authentication`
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

The token signing key is derived from the Jidoka vault root key with a separate
HMAC context. Desktop receives this root key from its menu application. A
hosted release must supply `JIDOKA_VAULT_KEY` through its normal secret
configuration.

## Planned separation

Keep the shared `Jidoka.Accounts.User`, `Jidoka.Accounts.Token`, and
`Jidoka.Accounts.Scope` contracts. Change each profile independently:

- Desktop can replace `desktop_password` with a local bootstrap token that the
  menu application creates and opens in the browser. Its policy can trust only
  a loopback-bound service and the local owner account.
- Hosted can replace `hosted_password` with OIDC, magic link, passkey, or
  another remote strategy. Its policy must fail closed and can later add
  tenant, role, and Agent access checks.
- API authentication stays separate from browser authentication. The current
  MCP principal is the single stored `owner` user. Its current access policy is
  the exact `mcp:catalog:read` bearer scope for the compiled profile.

Do not branch on the storage adapter inside controllers or LiveViews. Add the
new behavior to the compile-selected profile in `Jidoka.Authentication`, then
compile the correct profile into its artifact.

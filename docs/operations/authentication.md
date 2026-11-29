# Set up Jidoka authentication

Each installation has one Jidoka owner. Browser sign-in and owner-issued Link
credentials use that same owner ID. Existing owners keep their accounts and
Chat access when they upgrade. Apply the database migrations before you start
the new code.

## Standalone development

1. Run `mix setup` to create the development owner. Start Phoenix with
   `mix phx.server`. To use a different owner email on a fresh install, set
   `JIDOKA_OWNER_EMAIL` before you run `mix setup`.
2. Go to `http://localhost:4000/sign-in` and request an email for the saved
   owner address. The default address is `owner@jidoka.test`.
3. Open [the local mailbox](http://localhost:4000/dev/mailbox). Open the message,
   follow its link, and select **Sign in**. The first successful confirmation
   uses the link. Finish setup at `/`.

Development uses Swoosh's local mail adapter. The packaged Desktop app uses
its local-device sign-in.

## Hosted deployment

| Setting | Value |
| --- | --- |
| `JIDOKA_AUTH_ORIGIN` | Public HTTPS origin for this installation, with no path. Use loopback HTTP for local development. |
| `JIDOKA_OWNER_EMAIL` | Owner email to provision on a fresh install. This setting closes password registration. |
| `JIDOKA_AUTH_MAIL_FROM` | Sender address verified with Postmark. |
| `JIDOKA_POSTMARK_API_KEY` | Mail delivery credential. |
| `JIDOKA_GITHUB_CLIENT_ID`, `JIDOKA_GITHUB_CLIENT_SECRET` | GitHub OAuth App credentials. |
| `JIDOKA_GOOGLE_CLIENT_ID`, `JIDOKA_GOOGLE_CLIENT_SECRET` | Google OAuth web client credentials. |

Set the origin, owner email, and mail settings before you expose a fresh
installation. Existing owners can continue to sign in with their password.
Magic Link sign-in uses the saved owner email.

Register callbacks for each installation's origin. Append
`/auth/user/github/callback` in GitHub and `/auth/user/google/callback` in
Google. Use exact callbacks. A GitHub OAuth App can register up to ten
redirect URIs. Give each independent installation its own OAuth client and
secret. Deployments under the same operator can share a client if the operator
controls all registered origins and manages the secret for every deployment.
[GitHub registration](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app) ·
[Google web client registration](https://developers.google.com/identity/protocols/oauth2/web-server#creatingcred)

Sign in by email or password. Open **Settings** and link each configured
provider. You can then use the linked account on `/sign-in`. Jidoka uses the
stable ID from the provider to find the owner. The sign-in address at the
provider can differ from the owner's email.

Keep client secrets in the deployment secret store. Filter authorization
headers and OAuth callback query strings from proxy logs.

## Phoenix host

Add `jidoka_routes "/jidoka", auth: PickleWeb.JidokaAuth`. The host
validates its own session. The adapter supplies the verified host account ID.
Jidoka uses an explicit binding to resolve that account to the Jidoka owner.
See [the Pickle integration](embedded.md) for the adapter and migration.

## Connect a Link client

In **Settings**, select the protocol, enter a label, and give each operation
an exact target. Put one `operation target` pair on each line. For example,
`agents.get research` lets an MCP credential read the `research` Agent.
Copy the credential when Jidoka displays it. The credential expires in 30 days.
You can revoke it from the same screen. To rotate it, issue a replacement,
update the client, and revoke the old credential.

| Client | Connection |
| --- | --- |
| MCP | Send `Authorization: Bearer <credential>` on each request to `/api/mcp`. Use a client that accepts a bearer header. |
| A2A | Send the same header with an A2A credential for Agent Card and task requests under `/api/a2a`. |
| Native Link | Use a Link credential in the existing Phoenix bearer subprotocol at `/link/websocket`. |
| ACP | Set `JIDOKA_LINK_URL` to the native WebSocket URL and set `JIDOKA_LINK_TOKEN` to a Link credential for the stdio bridge. Set `JIDOKA_ACP_AGENT_ID` for the Agent to use. |

Add `/jidoka` before these paths on a mounted Phoenix host. Existing machine
clients can continue to use their configured `JIDOKA_LINK_CLIENTS` entries.
Their Agent IDs and exact grants still apply. A browser session, email link,
or provider access token does not act as a Link credential.

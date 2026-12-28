# MCP sign-in

The detail behind "Signing in" in `packages/entoli_core/lib/agent/mcp/AGENTS.md`:
the OAuth flow, the client Entoli is, the redirect, and where the tokens are
kept. Read it when changing a sign-in, the client metadata document or how
tokens are renewed.

## Signing in

A remote server that answers 401 is signed in to with OAuth, in the user's
browser (`auth/`): its protected-resource metadata, then its authorization
server's, which must offer S256. The client is, in order, the one the user
typed in the server's form, Entoli's client document where the server takes
one (`https://mcp.entoli.byterepair.io/oauth/client.json`), or one
registered on the spot. That document's one source is
`tool/mcp/oauth-client.json`: `ByteRepair/entoli-mcp` holds only a workflow
that reads it from this repository at the latest release, daily, and deploys
it to Pages, so it names the ports released apps listen on. A change to it is
live once a release carries it, or sooner by running that workflow with a
ref. The redirect is
a loopback port of three fixed ones, the document naming all three. The
`resource` parameter names the server, the issuer is checked, and the tokens
are kept in the secret store under `<server>.oauth`, renewed one request at a
time. A 403 asking for more scope is a sign-in again.

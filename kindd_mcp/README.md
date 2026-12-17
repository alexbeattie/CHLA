# KiNDD MCP Server

A standalone [Model Context Protocol](https://modelcontextprotocol.io/) server
that exposes read-only KiNDD Resource Navigator data over Streamable HTTP, so
AI clients (Claude Desktop, Cursor, ChatGPT, or KiNDD's own agent) can query
providers and Regional Centers directly.

This service is intentionally decoupled from the Django backend
(`maplocation/`): it is a thin wrapper around the existing **public** REST
API at `https://api.kinddhelp.com/api`, so it has no database access and no
write capability.

## Tools

- `search_providers` — search KiNDD healthcare providers by ZIP/location,
  insurance, diagnosis, age, and specialization. Returns a compact, trimmed
  result (`total_matches`, `returned`, `providers`).
- `find_regional_center_by_zip` — find the California Regional Center that
  serves a given ZIP code.

Both tools are public/read-only, matching the existing public KiNDD API.

## Local Setup

```bash
cd kindd_mcp
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
```

## Run (development)

Run from the repository root so the relative imports resolve correctly:

```bash
source kindd_mcp/.venv/bin/activate
python3 -m kindd_mcp.server
```

The MCP endpoint is now available at `http://localhost:8800/mcp`, with a
plain health check at `http://localhost:8800/health`.

## Run (production / ASGI)

```bash
source kindd_mcp/.venv/bin/activate
uvicorn kindd_mcp.server:app --host 0.0.0.0 --port 8800 --workers 4
```

## Pointing At A Different KiNDD API

By default the server calls the production API. To point at a local Django
backend instead, set in `.env`:

```bash
KINDD_API_BASE_URL=http://127.0.0.1:8000/api
```

## Testing

```bash
cd ..  # repo root
source kindd_mcp/.venv/bin/activate
python3 -m pytest kindd_mcp/tests/ -q
```

Tests are split into:

- `tests/test_kindd_client.py` — the thin HTTP client, with a fake
  `requests`-like session (no network calls).
- `tests/test_tools.py` — the LLM-facing formatting/compaction layer, with a
  fake client (no HTTP, no FastMCP).

## Manual Smoke Test

With the server running locally, use the official MCP client or the
[MCP Inspector](https://github.com/modelcontextprotocol/inspector). If
`KINDD_MCP_AUTH_TOKEN` is set, the Inspector's UI has a field for the
bearer token (or pass `Authorization: Bearer <token>` as a custom header).

```bash
npx @modelcontextprotocol/inspector http://localhost:8800/mcp
```

Or call a tool directly with the Python MCP client:

```python
import asyncio
from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client


async def main():
    async with streamablehttp_client("http://127.0.0.1:8800/mcp") as (read, write, _):
        async with ClientSession(read, write) as session:
            await session.initialize()
            result = await session.call_tool(
                "find_regional_center_by_zip", {"zip_code": "90001"}
            )
            print(result.structuredContent)


asyncio.run(main())
```

## Connecting From Claude Desktop / Cursor

Add a remote MCP server pointing at the deployed URL, including the bearer
token from [Authentication](#authentication):

```json
{
  "mcpServers": {
    "kindd": {
      "url": "https://mcp.kinddhelp.org/mcp",
      "headers": {
        "Authorization": "Bearer <your-token>"
      }
    }
  }
}
```

## Docker Image

This server is built to run as an ASGI app (`kindd_mcp.server:app`). A
`Dockerfile` is included, with the same build-context convention as
`maplocation/Dockerfile`: build from **inside `kindd_mcp/`**, not the repo
root.

```bash
cd kindd_mcp
docker build -t kindd-mcp .
docker run -p 8800:8800 --env-file .env kindd-mcp
```

See [Deployment](#deployment) below for the concrete Elastic Beanstalk
runbook used to actually run this in production.

## Authentication

This server requires a shared-secret bearer token once it's reachable
outside localhost. Clients send `Authorization: Bearer <token>`.

- Set `KINDD_MCP_AUTH_TOKEN` to enable auth. Leave it unset for local
  development only (the server then runs unauthenticated, logged clearly
  by `build_auth_provider` returning `None`).
- This intentionally is **not** FastMCP's `StaticTokenVerifier` (its own
  docs say never use it in production) and **not** full OAuth/JWT (overkill
  for a handful of trusted clients). It's a single secret, compared with
  `hmac.compare_digest`, loaded from the environment — see `auth.py`.
- Generate a strong token:

  ```bash
  python3 -c "import secrets; print(secrets.token_urlsafe(32))"
  ```

- In production, prefer storing it in AWS Secrets Manager
  (`kindd/prod/mcp-auth-token`) over a plain EB environment property — see
  `docker-entrypoint.sh`, which fetches it from there if
  `KINDD_MCP_AUTH_TOKEN` isn't already set.
- Rotate by updating the secret/environment property and restarting the
  environment; no code change needed.

## Deployment

The `kindd-mcp` application runs in the `kindd-mcp-shared` Elastic Beanstalk
environment in `us-west-2`. It shares an Application Load Balancer with
the Django API. Each application has its own target group and release.

For new environments or recovery, follow the [shared ALB guide](../docs/SHARED_ALB.md).
The listener owns the TLS certificates. Keep the idle timeout at 300 seconds
on the load balancer for long-running tool calls.

The production workflow deploys Django and the frontend. Deploy the MCP
bundle separately from `kindd_mcp/` with the EB CLI initialized for
`kindd-mcp` and the intended AWS account.

```bash
eb deploy kindd-mcp-shared --region us-west-2
curl -fsS https://mcp.kinddhelp.org/health
```

Verify `/mcp` rejects requests without a token and that an authenticated
client can initialize and list tools.

## Security Notes

- Before exposing the service, verify the instance role can read the
  [bearer token](#authentication) from Secrets Manager. The Docker entrypoint exits if it can’t load
  a nonempty `KINDD_MCP_AUTH_TOKEN`.
- The underlying KiNDD API itself remains public/read-only; this token only
  controls who can reach the MCP tool surface, not who can read provider
  data via the existing public API.
- Rotate the token (update the secret, then restart the environment) if it
  is ever exposed in a client config committed to source control, a log, or
  shared insecurely.

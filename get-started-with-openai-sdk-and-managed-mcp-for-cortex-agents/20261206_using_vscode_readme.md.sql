# Connect Snowflake MCP to VS Code

This guide connects a Snowflake-managed Model Context Protocol (MCP) server to GitHub Copilot in VS Code using a Programmatic Access Token (PAT). It assumes the MCP server already exists.

## 1. Prerequisites

- Current VS Code release with GitHub Copilot and Agent mode available.
- A Snowflake account and an existing MCP server.
- A non-administrative Snowflake role with access to the server and its underlying tools.
- Permission to use custom MCP servers and PAT authentication.

For personal testing, use a personal Snowflake account or an explicitly authorized sandbox. 

## 2. Verify VS Code MCP access

1. Sign in to GitHub Copilot using the account authorized for testing.
2. Open Settings (`Ctrl+,`) and search for `chat.mcp.access`.
3. For unrestricted personal testing, set it to `all` if the setting is available and editable.
4. Open the Command Palette (`Ctrl+Shift+P`) and run `Developer: Policy Diagnostics`.

Check these policies:

| Policy | Purpose |
| --- | --- |
| `ChatMCP` | Controls MCP access. |
| `McpGalleryServiceUrl` | Specifies the configured MCP registry. |

An applied policy does not by itself prove that custom servers are blocked. Check the effective setting value. If registry-only access is enforced, request approval for the Snowflake endpoint. A personal computer does not remove account-level policies.

## 3. Configure Snowflake permissions

Run as an authorized administrator. Replace the angle-bracket placeholders with your actual object names. The role name below is an example; reuse an existing suitable role if available.

```sql
CREATE ROLE IF NOT EXISTS MCP_ACCESS_ROLE;
GRANT ROLE MCP_ACCESS_ROLE TO USER <username>;

GRANT USAGE ON DATABASE <database> TO ROLE MCP_ACCESS_ROLE;
GRANT USAGE ON SCHEMA <database>.<schema> TO ROLE MCP_ACCESS_ROLE;
GRANT USAGE ON MCP SERVER <database>.<schema>.<server_name>
    TO ROLE MCP_ACCESS_ROLE;
GRANT USAGE ON WAREHOUSE <warehouse> TO ROLE MCP_ACCESS_ROLE;
```

Grant only the additional permissions required by the underlying MCP tools, such as Cortex Analyst, Cortex Search or stored procedures. Warehouse access is needed where the tools execute warehouse-backed queries.

## 4. Generate a Snowflake PAT

In Snowsight, open your user profile and locate Programmatic Access Tokens. Generate a token using the approved role restriction and an appropriate expiration period. Alternatively, where authorized, use SQL:

```sql
ALTER USER <username> ADD PROGRAMMATIC ACCESS TOKEN VSCODE_MCP_PAT
    ROLE_RESTRICTION = 'MCP_ACCESS_ROLE'
    DAYS_TO_EXPIRY = 7;
```

The seven-day lifetime is an example for testing. Your authentication and network policies must permit PAT usage. Copy the token secret securely when generated. Do not commit it to Git, paste it into chat, or disable security policies to make authentication work.

## 5. Configure the MCP server in VS Code

Open your project folder, then run `MCP: Open Workspace Configuration` from the Command Palette. Save the following as `.vscode/mcp.json`:

```json
{
  "inputs": [
    {
      "type": "promptString",
      "id": "snowflake-pat",
      "description": "Snowflake PAT",
      "password": true
    }
  ],
  "servers": {
    "sales-mcp-server": {
      "type": "http",
      "url": "https://<account_identifier>.snowflakecomputing.com/api/v2/databases/<database>/schemas/<schema>/mcp-servers/<server_name>",
      "headers": {
        "Authorization": "Bearer ${input:snowflake-pat}"
      }
    }
  }
}
```

Replace the URL placeholders with the actual Snowflake MCP endpoint. Keep the `servers` property (not `mcpServers`). VS Code prompts for the token rather than storing it directly in the JSON file.

For user-level configuration instead, run `MCP: Open User Configuration`.

## 6. Start and validate the connection

1. Save `mcp.json`.
2. Run `MCP: List Servers`.
3. Select `sales-mcp-server` and choose **Start**.
4. Enter the PAT when prompted and review the server trust prompt.
5. Open Copilot Chat in Agent mode and inspect the tools selector.
6. Confirm the Snowflake tools are available and execute a permitted read-only test.

Example prompts:

```text
List the available Snowflake MCP tools and explain what each does.
```

```text
Use an available Snowflake MCP tool to answer a simple business question
using the authorized test dataset. Identify the tool used.
```

Inspect the MCP server output in VS Code if startup or tool discovery fails.

## 7. Troubleshooting

| Symptom | Checks |
| --- | --- |
| Server missing from MCP: List Servers | Verify filename, JSON syntax, workspace trust, effective MCP access setting and organizational policies. |
| No Start action in mcp.json | Verify configuration discovery and MCP access; try `Developer: Reload Window`. |
| Server appears but cannot start | Inspect server output, endpoint URL, network connectivity and trust prompts. |
| HTTP 401 | Check token validity, expiration, authentication headers and authentication policy. |
| HTTP 403 | Check role grants, network restrictions and applicable security policies. |
| OAuth role ALL explicitly blocked | Check OAuth requested scope, allowed/blocked roles and user default role. Use an approved non-admin role. |
| Connected but no tools | Inspect server tool configuration and role permissions. |
| Tools discovered but execution fails | Check underlying tool, data and warehouse permissions. |

### Known issue from initial testing

The workspace configuration was recognized, but the MCP server was absent from the server list and no Start action appeared. Policy Diagnostics showed account-managed `ChatMCP` and `McpGalleryServiceUrl` policies. The effective restriction was not confirmed. Validate discovery before making further Snowflake authentication changes.

## 8. OAuth alternative

PAT is the primary approach in this guide. OAuth requires a Snowflake security integration, registered client credentials, compatible redirect URIs and an approved role scope. If VS Code requests manual client registration, use the redirect URIs shown by the client and follow the Snowflake documentation. Do not allow administrative roles simply to resolve an OAuth error. OAuth is not required for the PAT-based configuration above.

## 9. Acceptance checklist

- [ ] MCP access is permitted by effective VS Code policies.
- [ ] Snowflake MCP server appears in the server list.
- [ ] Server starts and authenticates successfully.
- [ ] Copilot discovers the Snowflake tools.
- [ ] A permitted read-only tool call succeeds.
- [ ] No credentials are committed to source control.

## References

- [VS Code MCP servers](https://code.visualstudio.com/docs/copilot/customization/mcp-servers)
- [Snowflake-managed MCP servers](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-mcp)
- [Snowflake programmatic access tokens](https://docs.snowflake.com/en/user-guide/programmatic-access-tokens)

> Validation status: This guide is based on the configuration and troubleshooting discussion. End-to-end connectivity has not yet been verified. UI labels and policy options may vary by VS Code version.

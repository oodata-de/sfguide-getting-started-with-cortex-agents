USE ROLE ACCOUNTADMIN;
USE WAREHOUSE SALES_INTELLIGENCE_WH;
USE DATABASE SALES_INTELLIGENCE;
USE SCHEMA DATA;
CREATE OR REPLACE SECURITY INTEGRATION SALES_MCP_OAUTH
    TYPE = OAUTH
    ENABLED = TRUE
    OAUTH_CLIENT = CUSTOM
    OAUTH_CLIENT_TYPE = 'CONFIDENTIAL'
    OAUTH_REDIRECT_URI = 'http://localhost:3000/oauth/callback'
    OAUTH_ALLOW_NON_TLS_REDIRECT_URI = TRUE  -- Allow HTTP for localhost development
    OAUTH_ISSUE_REFRESH_TOKENS = TRUE
    OAUTH_REFRESH_TOKEN_VALIDITY = 86400
    COMMENT = 'OAuth integration for Sales Intelligence MCP Server - Local Development';

-- Retrieve OAuth client credentials (SAVE THESE!)
SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('SALES_MCP_OAUTH');

-- ============================================
-- CREATE MCP SERVER WITH TOOLS
-- ============================================

-- Create the MCP Server that exposes Cortex Agent
CREATE OR REPLACE MCP SERVER SALES_INTELLIGENCE_MCP
    FROM SPECIFICATION $$
    tools:
      # Cortex Agent for sales intelligence
      - name: "sales-intelligence-agent"
        type: "CORTEX_AGENT_RUN"
        identifier: "SALES_INTELLIGENCE.DATA.SALES_INTELLIGENCE_AGENT"
        description: "AI agent for sales intelligence that can search conversations, analyze metrics, and query sales data"
        title: "Sales Intelligence Agent"
    $$;
-- name: how MCP clients identifies the tool
-- type: tells snowflake this invokes a cortex agent
-- identifier: FQN
-- description:helsp AI clients decide when to use tool


-- Grant permissions
GRANT USAGE ON MCP SERVER SALES_INTELLIGENCE.DATA.SALES_INTELLIGENCE_MCP TO ROLE SALES_INTELLIGENCE_ROLE;

-- Grant access to OAuth integration
GRANT USAGE ON INTEGRATION SALES_MCP_OAUTH TO ROLE SALES_INTELLIGENCE_ROLE;

GRANT USAGE ON AGENT SALES_INTELLIGENCE.DATA.SALES_INTELLIGENCE_AGENT TO ROLE SALES_INTELLIGENCE_ROLE;

-- Verify the configuration
DESC SECURITY INTEGRATION SALES_MCP_OAUTH;

-- View the created MCP server
SHOW MCP SERVERS IN SCHEMA SALES_INTELLIGENCE.DATA;

-- Describe the MCP server to see its configuration
DESCRIBE MCP SERVER SALES_INTELLIGENCE_MCP;


SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('SALES_MCP_OAUTH');

-- VSCODe 
CREATE SECURITY INTEGRATION VSCODE_MCP_OAUTH
    TYPE = OAUTH
    OAUTH_CLIENT = CUSTOM
    ENABLED = TRUE
    OAUTH_CLIENT_TYPE = 'CONFIDENTIAL'
    OAUTH_REDIRECT_URI = 'http://127.0.0.1:33418'
    OAUTH_ALTERNATE_REDIRECT_URIS = (
        'https://vscode.dev/redirect'
    )
    OAUTH_ALLOW_NON_TLS_REDIRECT_URI = TRUE
    OAUTH_ENFORCE_PKCE = TRUE
    OAUTH_ISSUE_REFRESH_TOKENS = TRUE
    OAUTH_USE_SECONDARY_ROLES = NONE
    ALLOWED_ROLES_LIST = ('ACCOUNTADMIN');

SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS(
    'VSCODE_MCP_OAUTH'
);

DESC SECURITY INTEGRATION VSCODE_MCP_OAUTH;

ALTER SECURITY INTEGRATION VSCODE_MCP_OAUTH
SET ALLOWED_ROLES_LIST = ('sales_intelligence_role');

ALTER SCHEMA SALES_INTELLIGENCE.DATA
SET OAUTH_SCOPES_SUPPORTED = 'session:role:sales_intelligence_role';

-- MCP configuration is managed at the organizational account level.
-- The two relevant policies are:
-- Policy	Implication
-- ChatMCP	Your organization controls which MCP servers you can access.
-- McpGalleryServiceUrl	Your organization has configured an MCP registry or gallery.
-- The combination strongly suggests that your organization may restrict MCP access to approved servers.


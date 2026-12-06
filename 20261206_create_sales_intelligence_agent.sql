-- Create the Sales Intelligence agent from a staged agent_spec.yaml
-- Source spec: agent_stage/agent_spec.yaml (sales_intelligence.agent.yaml with warehouse set)

-- Stage must use server-side encryption so the agent service can read the spec
CREATE STAGE IF NOT EXISTS SALES_INTELLIGENCE.DATA.AGENT_SPECS
  DIRECTORY = (ENABLE = TRUE)
  ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
  COMMENT = 'Cortex Agent specification files';

-- Copy the spec from this workspace to the stage (file must be named agent_spec.yaml)
COPY FILES INTO @SALES_INTELLIGENCE.DATA.AGENT_SPECS/sales_intelligence_agent_v2/
  FROM 'snow://workspace/USER$.PUBLIC."sfguide-getting-started-with-cortex-agents"/versions/live/agent_stage/'
  FILES = ('agent_spec.yaml');

-- COPY GRANTS keeps existing grants (e.g. USAGE to SALES_INTELLIGENCE_ROLE)
CREATE OR REPLACE AGENT SALES_INTELLIGENCE.DATA.SALES_INTELLIGENCE_AGENT_V2
  COPY GRANTS
  FROM @SALES_INTELLIGENCE.DATA.AGENT_SPECS/sales_intelligence_agent_v2;

-- FROM @stage does not accept COMMENT or PROFILE, so set them afterwards
ALTER AGENT SALES_INTELLIGENCE.DATA.SALES_INTELLIGENCE_AGENT_V2
  SET COMMENT = 'A sales intelligence agent that analyzes B2B sales data by combining structured deal metrics with unstructured sales conversation insights';

ALTER AGENT SALES_INTELLIGENCE.DATA.SALES_INTELLIGENCE_AGENT_V2
  SET PROFILE = '{"display_name": "SALES_INTELLIGENCE_AGENT", "avatar": "SparklesAgentIcon"}';

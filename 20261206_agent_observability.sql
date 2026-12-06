-- =====================================================================
-- Observability story: SALES_INTELLIGENCE.DATA.SALES_INTELLIGENCE_AGENT_V2
-- Each chapter answers one question and sets up the next.
-- Source: SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS (requires MONITOR on the agent)
-- Note: token counts here are best-effort; use CORTEX_AGENT_USAGE_HISTORY for billing.
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE COMPUTE_WH;


-- ---------------------------------------------------------------------
-- Chapter 1: What happened?  Activity overview by run.
-- How many requests, threads and users, over what time window.
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT * FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
)
SELECT
  COALESCE(RECORD_ATTRIBUTES:"snow.ai.observability.run.name"::STRING, '(interactive)') AS run_name,
  COUNT_IF(RECORD:name = 'AgentV2RequestResponseInfo')                                   AS requests,
  COUNT(DISTINCT RECORD_ATTRIBUTES:"snow.ai.observability.agent.thread_id")              AS threads,
  COUNT(DISTINCT RECORD_ATTRIBUTES:"snow.ai.observability.user.name")                    AS users,
  MIN(TIMESTAMP)                                                                         AS first_event,
  MAX(TIMESTAMP)                                                                         AS last_event
FROM events
GROUP BY 1
ORDER BY first_event DESC;


-- ---------------------------------------------------------------------
-- Chapter 2: Did it work?  Request health and latency.
-- Status codes plus p50/p90/max end-to-end duration (ms).
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT * FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
)
SELECT
  RECORD_ATTRIBUTES:"snow.ai.observability.agent.status"::STRING             AS status,
  RECORD_ATTRIBUTES:"snow.ai.observability.agent.status.code"::STRING        AS status_code,
  COUNT(*)                                                                   AS requests,
  MEDIAN(RECORD_ATTRIBUTES:"snow.ai.observability.agent.duration"::NUMBER)   AS p50_ms,
  APPROX_PERCENTILE(RECORD_ATTRIBUTES:"snow.ai.observability.agent.duration"::NUMBER, 0.9) AS p90_ms,
  MAX(RECORD_ATTRIBUTES:"snow.ai.observability.agent.duration"::NUMBER)      AS max_ms
FROM events
WHERE RECORD:name = 'AgentV2RequestResponseInfo'
GROUP BY 1, 2
ORDER BY requests DESC;


-- ---------------------------------------------------------------------
-- Chapter 3: Was it any good?  LLM-judge evaluation scores.
-- Average score per metric, plus how many answers scored below 0.5.
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT * FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
)
SELECT
  RECORD_ATTRIBUTES:"snow.ai.observability.run.name"::STRING           AS run_name,
  RECORD_ATTRIBUTES:"ai.observability.eval.metric_name"::STRING        AS metric,
  COUNT(*)                                                             AS scored_records,
  ROUND(AVG(RECORD_ATTRIBUTES:"ai.observability.eval_root.score"::FLOAT), 2) AS avg_score,
  COUNT_IF(RECORD_ATTRIBUTES:"ai.observability.eval_root.score"::FLOAT < 0.5) AS below_0_5
FROM events
WHERE RECORD_ATTRIBUTES:"ai.observability.eval.metric_name" IS NOT NULL
  AND RECORD_ATTRIBUTES:"ai.observability.eval_root.score" IS NOT NULL
GROUP BY 1, 2
ORDER BY 1, 2;


-- ---------------------------------------------------------------------
-- Chapter 4: Why?  Which tools did the agent actually pick?
-- Compare against the tools configured on the agent; a configured tool with
-- zero selections is a routing problem, not a data problem.
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT *,
    COALESCE(RECORD_ATTRIBUTES:"ai.observability.input_id",
             RECORD_ATTRIBUTES:"snow.ai.observability.input_id")::STRING AS input_id
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
),
selected AS (
  SELECT DISTINCT input_id, t.value::STRING AS tool_name
  FROM events,
  LATERAL FLATTEN(input => TRY_PARSE_JSON(
    RECORD_ATTRIBUTES:"snow.ai.observability.agent.planning.tool_selection.name"::STRING)) t
  WHERE RECORD:name ILIKE 'ReasoningAgentStepPlanning%'
),
configured AS (
  SELECT column1 AS tool_name
  FROM VALUES ('SALES_METRICS_VIEW'), ('Sales_Conversation_search'), ('code_execution')
)
SELECT
  c.tool_name,
  COUNT(s.input_id) AS requests_using_tool,
  (SELECT COUNT(DISTINCT input_id) FROM events WHERE RECORD:name = 'AgentV2RequestResponseInfo') AS total_requests
FROM configured c
LEFT JOIN selected s USING (tool_name)
GROUP BY 1
ORDER BY requests_using_tool DESC;


-- ---------------------------------------------------------------------
-- Chapter 5: Expected vs actual tools, per question.
-- Ground truth comes from the evaluation dataset; questions without
-- ground_truth_invocations only check the final answer.
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT *,
    COALESCE(RECORD_ATTRIBUTES:"ai.observability.input_id",
             RECORD_ATTRIBUTES:"snow.ai.observability.input_id")::STRING AS input_id
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
),
ground_truth AS (
  SELECT
    input_id,
    RECORD_ATTRIBUTES:"ai.observability.agent_ground_truth.query_text"::STRING AS question,
    TRY_PARSE_JSON(RECORD_ATTRIBUTES:"ai.observability.agent_ground_truth.expected_tools"::STRING) AS gt
  FROM events
  WHERE RECORD:name = 'CortexAgentGroundTruth'
),
expected AS (
  SELECT g.input_id, ARRAY_UNIQUE_AGG(i.value:tool_name::STRING) AS expected_tools
  FROM ground_truth g,
  LATERAL FLATTEN(input => g.gt:ground_truth_invocations) i
  GROUP BY 1
),
actual AS (
  SELECT input_id, ARRAY_UNIQUE_AGG(t.value::STRING) AS actual_tools
  FROM events,
  LATERAL FLATTEN(input => TRY_PARSE_JSON(
    RECORD_ATTRIBUTES:"snow.ai.observability.agent.planning.tool_selection.name"::STRING)) t
  WHERE RECORD:name ILIKE 'ReasoningAgentStepPlanning%'
  GROUP BY 1
)
SELECT
  g.question,
  e.expected_tools,
  COALESCE(a.actual_tools, ARRAY_CONSTRUCT()) AS actual_tools,
  CASE
    WHEN e.expected_tools IS NULL                                        THEN 'no tool ground truth'
    WHEN ARRAY_SIZE(ARRAY_EXCEPT(e.expected_tools, COALESCE(a.actual_tools, ARRAY_CONSTRUCT()))) = 0 THEN 'match'
    ELSE 'missing: ' || ARRAY_TO_STRING(ARRAY_EXCEPT(e.expected_tools, COALESCE(a.actual_tools, ARRAY_CONSTRUCT())), ', ')
  END AS verdict
FROM ground_truth g
LEFT JOIN expected e USING (input_id)
LEFT JOIN actual   a USING (input_id)
ORDER BY verdict DESC, g.question;


-- ---------------------------------------------------------------------
-- Chapter 6: What did the worst answers look like?
-- Each metric emits a score span and a separate explanation span sharing
-- target_record_id; requests link to scores through input_id.
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT *,
    COALESCE(RECORD_ATTRIBUTES:"ai.observability.input_id",
             RECORD_ATTRIBUTES:"snow.ai.observability.input_id")::STRING AS input_id
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
),
evals AS (
  SELECT
    input_id,
    RECORD_ATTRIBUTES:"ai.observability.eval.target_record_id"::STRING AS target_record_id,
    RECORD_ATTRIBUTES:"ai.observability.eval.metric_name"::STRING      AS metric
  FROM events
  WHERE RECORD_ATTRIBUTES:"ai.observability.eval_root.score" IS NOT NULL
),
details AS (
  SELECT
    RECORD_ATTRIBUTES:"ai.observability.eval.target_record_id"::STRING AS target_record_id,
    RECORD_ATTRIBUTES:"ai.observability.eval.metric_name"::STRING      AS metric,
    MAX(RECORD_ATTRIBUTES:"ai.observability.eval_root.score"::FLOAT)   AS score,
    MAX(RECORD_ATTRIBUTES:"ai.observability.eval.explanation"::STRING) AS judge_explanation
  FROM events
  WHERE RECORD_ATTRIBUTES:"ai.observability.eval.metric_name" IS NOT NULL
  GROUP BY 1, 2
),
requests AS (
  SELECT
    input_id,
    RECORD_ATTRIBUTES:"ai.observability.record_root.input"::STRING  AS question,
    RECORD_ATTRIBUTES:"ai.observability.record_root.output"::STRING AS answer
  FROM events
  WHERE RECORD:name = 'AgentV2RequestResponseInfo'
)
SELECT
  r.question,
  d.score,
  LEFT(d.judge_explanation, 600) AS judge_explanation,
  LEFT(r.answer, 400)            AS answer_preview
FROM evals v
JOIN details  d USING (target_record_id, metric)
JOIN requests r USING (input_id)
WHERE v.metric = 'answer_correctness'
ORDER BY d.score, r.question
LIMIT 10;


-- ---------------------------------------------------------------------
-- Chapter 6b: Inside the planner.  For questions that needed metrics,
-- what was the agent thinking when it chose search instead?
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT *,
    COALESCE(RECORD_ATTRIBUTES:"ai.observability.input_id",
             RECORD_ATTRIBUTES:"snow.ai.observability.input_id")::STRING AS input_id
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
),
needs_metrics AS (
  SELECT input_id
  FROM events,
  LATERAL FLATTEN(input => TRY_PARSE_JSON(
    RECORD_ATTRIBUTES:"ai.observability.agent_ground_truth.expected_tools"::STRING):ground_truth_invocations) i
  WHERE RECORD:name = 'CortexAgentGroundTruth'
    AND i.value:tool_name::STRING = 'SALES_METRICS_VIEW'
)
SELECT
  RECORD_ATTRIBUTES:"snow.ai.observability.agent.planning.query"::STRING              AS question,
  RECORD_ATTRIBUTES:"snow.ai.observability.agent.planning.tool_selection.name"::STRING AS selected_tools,
  LEFT(RECORD_ATTRIBUTES:"snow.ai.observability.agent.planning.thinking_response"::STRING, 800) AS planner_thinking
FROM events
WHERE RECORD:name ILIKE 'ReasoningAgentStepPlanning%'
  AND input_id IN (SELECT input_id FROM needs_metrics)
ORDER BY question;


-- ---------------------------------------------------------------------
-- Chapter 7: What did it cost?  Token usage per request (best-effort).
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT * FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
)
SELECT
  COUNT(*)                                                                        AS requests,
  SUM(RECORD_ATTRIBUTES:"snow.ai.observability.token_count.input"::NUMBER)        AS input_tokens,
  SUM(RECORD_ATTRIBUTES:"snow.ai.observability.token_count.output"::NUMBER)       AS output_tokens,
  SUM(RECORD_ATTRIBUTES:"snow.ai.observability.token_count.cache_read_input"::NUMBER) AS cache_read_tokens,
  ROUND(AVG(RECORD_ATTRIBUTES:"snow.ai.observability.token_count.total"::NUMBER)) AS avg_total_tokens_per_request
FROM events
WHERE RECORD:name = 'CORTEX_AGENT_REQUEST';


-- ---------------------------------------------------------------------
-- Chapter 8: The verdict.  Is the agent refusing because of access?
-- Count answers that say a tool is unavailable, then confirm the grant gap.
-- ---------------------------------------------------------------------
WITH events AS (
  SELECT * FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'SALES_INTELLIGENCE', 'DATA', 'SALES_INTELLIGENCE_AGENT_V2', 'CORTEX AGENT'))
)
SELECT
  COUNT_IF(RECORD_ATTRIBUTES:"ai.observability.record_root.output"::STRING
           ILIKE ANY ('%isn''t available%', '%don''t have access%', '%not available to your role%')) AS access_refusals,
  COUNT(*) AS requests
FROM events
WHERE RECORD:name = 'AgentV2RequestResponseInfo';

-- The evaluation ran as SALES_INTELLIGENCE_ROLE (role.name on CORTEX_AGENT_REQUEST events).
-- SELECT on the base table SALES_METRICS is not enough: the role also needs SELECT on the semantic view.
SHOW GRANTS ON SEMANTIC VIEW SALES_INTELLIGENCE.DATA.SALES_METRICS_VIEW;

-- Fix (review before running), then re-run the evaluation and Chapters 3-5:
-- GRANT SELECT ON SEMANTIC VIEW SALES_INTELLIGENCE.DATA.SALES_METRICS_VIEW TO ROLE SALES_INTELLIGENCE_ROLE;

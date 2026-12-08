---
stage: AI Platform
group: AI Core Infra
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: GitLab Duo Agent Platform observability (Rails)
---

The GitLab Duo Agent Platform (formerly GitLab Duo Workflow Service) uses the following monitoring and observability instrumentation in the GitLab Rails monolith.
Workhorse-side instrumentation is not covered.

## Prometheus metrics

### Existing metrics

These metrics track AI audit event persistence only.
The dropped counter lives in `Ai::DuoWorkflows::IngestAuditEventsService`
(`ee/app/services/ai/duo_workflows/ingest_audit_events_service.rb`).
The insert histogram lives in `AuditEvents::AiAuditEvents::ClickHouseIngest`
(`ee/app/services/audit_events/ai_audit_events/click_house_ingest.rb`).
The others live in `AuditEvents::AiAuditEvents::WriteService`
(`ee/app/services/audit_events/ai_audit_events/write_service.rb`).

| Metric name | Type | Labels | What it tracks |
| --- | --- | --- | --- |
| `gitlab_ai_audit_events_buffered_total` | Counter | none | AI audit events enqueued to the ClickHouse Redis write buffer. Moves when the `ai_audit_events_direct_clickhouse_insert` feature flag is disabled, and for callers that don't opt in to direct inserts, such as the Claude Code transcript sync. |
| `gitlab_ai_audit_events_clickhouse_insert_duration_seconds` | Histogram | `result: :success`, `:error`, `:circuit_open`, `:throttled` | Duration of one job's direct ClickHouse insert. With `circuit_open`, the insert is skipped within milliseconds because the circuit breaker is open after repeated ClickHouse failures. With `throttled`, the insert is skipped after waiting up to 0.8 seconds because all 20 insert slots, which every Sidekiq process shares, are in use, and the batch goes through the store-only retry. |
| `gitlab_ai_audit_events_dropped_total` | Counter | `reason: :malformed`, `:unknown_event`, `:retries_exhausted`, `:store_retries_exhausted` | AI audit events dropped. `retries_exhausted` counts the events in a `ProcessAuditEventsWorker` job that ran out of retries before it was stored, streamed, or logged. `store_retries_exhausted` counts the events whose store-only retry ran out; the first run streamed and logged them, so only the stored copy is lost. |
| `gitlab_ai_audit_events_pg_fallback_total` | Counter | none | AI audit events stored by PostgreSQL when ClickHouse is unavailable |
| `gitlab_ai_audit_events_stored_total` | Counter | `store: :postgresql`, `:clickhouse` | AI audit events written to a store. A retried job counts them again. `clickhouse` moves only when the `ai_audit_events_direct_clickhouse_insert` feature flag is enabled. |

### GraphQL subscriptions

| Metric name | Type | Labels | What it tracks |
| --- | --- | --- | --- |
| `gitlab_duo_agent_platform_graphql_subscriptions_total` | Counter | `event` (`subscribe`) | `workflowEventsUpdated` subscriptions created |
| `gitlab_graphql_subscription_rejected_total` | Counter | `subscription`, `reason` (`session_cap_exceeded`, `user_cap_exceeded`) | Subscriptions rejected because the user reached the subscription cap |

Every update to a session runs `workflowEventsUpdated` once for each live subscription.
To bound that work, `workflowEventsUpdated` allows a user at most 20 live subscriptions on one session
and 100 across all sessions. The cap applies when a subscription is created. Existing subscriptions
keep receiving updates, and the new subscription is rejected with the `Too many subscriptions` error.
Counts are kept in Redis. Each open connection refreshes its claims every 5 minutes, and claims not refreshed
for 15 minutes are dropped, so connections that die without cleanup free their slots within minutes.
If Redis is unavailable, the cap is not enforced.

### Missing metrics (gaps to address)

The following are important signals that have no Prometheus coverage.
Internal events exist for some of them, but those feed analytics pipelines, not alerting or dashboards.

| Signal | Suggested metric name | Type | Suggested labels |
| --- | --- | --- | --- |
| Session lifecycle transitions (created, started, finished, stopped, dropped, resumed) | `gitlab_duo_agent_platform_sessions_total` | Counter | `status` |
| Stuck sessions cleaned up by cron | `gitlab_duo_agent_platform_stuck_sessions_total` | Counter | none |
| Workflow execution start, finish, retry | `gitlab_duo_agent_platform_workflow_executions_total` | Counter | `event` (start, finish, retry) |
| CI workload pipeline completion | `gitlab_duo_agent_platform_workload_pipelines_total` | Counter | `status`, `workflow_definition` |
| CI workload pipeline duration | `gitlab_duo_agent_platform_workload_pipeline_duration_seconds` | Histogram | `status`, `workflow_definition` |
| Model Context Protocol (MCP) tool call start and finish | `gitlab_duo_agent_platform_mcp_tool_calls_total` | Counter | `tool_name`, `success` |
| MCP tool call duration | `gitlab_duo_agent_platform_mcp_tool_call_duration_seconds` | Histogram | `tool_name` |
| gRPC calls to GitLab Duo Workflow Service (latency and errors) | `gitlab_duo_workflow_service_grpc_requests_total` and `gitlab_duo_workflow_service_grpc_request_duration_seconds` | Counter and Histogram | `method`, `status` |
| `POST /ai/duo_workflows/direct_access` rate limit hits | `gitlab_duo_agent_platform_rate_limit_hits_total` | Counter | `endpoint` |
| Vulnerability workflow triggers | `gitlab_duo_agent_platform_vulnerability_workflow_triggers_total` | Counter | `workflow_definition` |
| GraphQL `duoWorkflowWorkflows` query calls (executor polling) | `gitlab_duo_agent_platform_graphql_workflow_queries_total` | Counter | `status` (success, error) |
| GraphQL `toolCallApproved` field resolutions | `gitlab_duo_agent_platform_tool_call_approved_checks_total` | Counter | `approved` (true/false) |
| GraphQL mutations (`create`, `deleteWorkflow`, `updateAgentPrivileges`, `updateToolCallApprovals`) | `gitlab_duo_agent_platform_graphql_mutations_total` | Counter | `mutation`, `status` |

## Internal events (GitLab Analytics / Snowplow)

These feed product analytics and are not suitable for alerting or service-level objectives (SLOs).
Event definitions live under `ee/config/events/`, except the MCP tool call and connection failure events, which live under `config/events/`.

### Session lifecycle

All carry `label` (flow type, for example `chat`), `property` (environment, for example `web`),
and `value` (session ID). Identifiers: `user`, `project`, `namespace`.

| Event | Trigger location | What it tracks |
| --- | --- | --- |
| `agent_platform_session_created` | `WorkflowEventTracking` concern | Session record created |
| `agent_platform_session_started` | `WorkflowEventTracking` concern | Session started by executor |
| `agent_platform_session_finished` | `WorkflowEventTracking` concern | Session finished cleanly |
| `agent_platform_session_stopped` | `WorkflowEventTracking` concern | Session stopped by user |
| `agent_platform_session_dropped` | `WorkflowEventTracking` concern | Session dropped on error |
| `agent_platform_session_resumed` | `WorkflowEventTracking` concern | Session resumed after pause |
| `agent_platform_session_input_required` | `WorkflowEventTracking` concern | Session paused to wait for user input. Not sent for chat or interactive Duo CLI sessions (including ACP) |
| `cleanup_stuck_agent_platform_session` | `CleanStuckWorkflowsService` | Stuck session cleaned up by cron. `property` = new status |

### Workflow execution

Carry `label` (workflow type), `property` (request ID), `workflow_id`. Identifier: `user`.

| Event | Trigger location | What it tracks |
| --- | --- | --- |
| `start_duo_workflow_execution` | `WorkflowEventTracking` concern | Workflow execution started |
| `finish_duo_workflow_execution` | `WorkflowEventTracking` concern | Workflow execution finished |
| `retry_duo_workflow_execution` | `WorkflowEventTracking` concern | Workflow retried |

### CI workload completion

Fired in `WorkloadMetrics` concern
(`ee/app/services/ai/duo_workflows/concerns/workload_metrics.rb`),
triggered by `UpdateWorkflowStatusEventWorker`. Also has an extra tracker
(`Gitlab::Tracking::AiTracking`).

| Event | Additional properties | What it tracks |
| --- | --- | --- |
| `duo_workflow_workload_completed` | `label` = pipeline status, `property` = build failure reason, `value` = pipeline duration in seconds, `workflow_id`, `workflow_definition` | CI pipeline for a workload completed (success or failure) |

### MCP tool calls

Carry `tool_name`, `request_id`, `mcp_client_name`, `mcp_client_version`. Identifier: `user`. In EE, also `project` and `namespace` when the call targets one.
When the call used an alias, both events also carry `canonical_tool_name`, the name the alias stands for.
In EE, `Gitlab::Tracking::AiTracking` also records both events in `ai_usage_events`, without the MCP client fields.

| Event | Additional properties | What it tracks |
| --- | --- | --- |
| `start_mcp_tool_call` | none | MCP tool call started |
| `finish_mcp_tool_call` | `has_tool_call_success`, `failure_reason`, `error_status`, `dispatched_tool_name` | MCP tool call finished. `dispatched_tool_name` is set only for aggregated tools. |

### MCP connection failures

Fired before a request reaches tool dispatch, so failed connections appear next to tool calls.
Both events carry `mcp_client_name` and `mcp_client_version`, and `oauth_application_id` when known.

| Event | Identifiers | Additional properties | What it tracks |
| --- | --- | --- | --- |
| `register_oauth_dynamic_application` | none | `response_status` | OAuth dynamic client registration (`POST /oauth/register`), on success and failure. The client fields come from the `User-Agent`. |
| `deny_mcp_server_access` | `user` | `denial_reason` | MCP request rejected because the MCP server is not available to the user. Matches the `permission_denied` line in `mcp.log`. |

### Vulnerability workflow triggers

Fired in `Workflows#track_event`
(`ee/lib/api/ai/duo_workflows/workflows.rb`) only when the workflow definition
matches a known vulnerability workflow.

| Event | Workflow definition | What it tracks |
| --- | --- | --- |
| `trigger_sast_vulnerability_fp_detection_workflow` | Static Application Security Testing (SAST) FP detection | SAST false-positive detection workflow triggered |
| `trigger_sast_vulnerability_resolution_workflow` | SAST resolution | SAST resolution workflow triggered |
| `trigger_secret_detection_vulnerability_fp_detection_workflow` | Secret detection FP | Secret detection false-positive workflow triggered |

## GraphQL API

The `duoWorkflowWorkflows` field is exposed on both the root query type and
`ProjectType`.
The `duoWorkflowWorkflows` field is the primary interface used by the GitLab Duo Workflow Service executor to poll session state on every execution cycle.

The GraphQL layer has no observability instrumentation.
No Prometheus metrics, internal events, error tracking, or structured logging exist in any
resolver, type, mutation, or subscription for this surface.

### Queries

| Field | Where exposed | What it returns |
| --- | --- | --- |
| `duoWorkflowWorkflows` | Root query and `ProjectType` | Session list filtered by `workflowId`, `projectPath`, `projectId`, `type`, `environment`, `statusGroup`, and others |

Key fields fetched by the executor on each poll cycle: `statusName`, `projectId`,
`project` (languages, URLs, context exclusion settings), `namespaceId`,
`namespace` (AI settings including `promptInjectionProtectionLevel`),
`agentPrivilegesNames`, `preApprovedAgentPrivilegesNames`, `mcpEnabled`,
`allowAgentToRequestUser`, `latestCheckpoint` (with `compressedCheckpoint`
available in GitLab 19.0), `archived`, `stalled`.

### Field resolvers

| Field | What it does |
| --- | --- |
| `toolCallApproved(toolName, toolCallArgs)` | Checks whether a specific tool call is approved for the session. Called on every tool invocation |
| `auditEvents` | Returns AI audit events for the session. Gated by `read_agent_artifacts` ability (GitLab 19.0+) |

### Mutations

| Mutation | What it does |
| --- | --- |
| `duoWorkflowsCreate` | Creates a new workflow session |
| `duoWorkflowsDeleteWorkflow` | Deletes a workflow session |
| `duoWorkflowsUpdateAgentPrivileges` | Updates agent privilege grants for a session |
| `duoWorkflowsUpdateToolCallApprovals` | Updates per-session tool call approval policy |

### Subscriptions

| Subscription | What it does |
| --- | --- |
| `duoWorkflowsWorkflowEventsUpdated` | Streams live checkpoint events to the workflow owner; restricted to the session owner (not compliance reviewers) |

## Error tracking (Sentry)

`Gitlab::ErrorTracking.track_exception` is called with workflow context in:

- `CreateWorkflowService`: workflow creation failures
- `DestroyWorkflowService`: workflow deletion failures
- `GenerateWorkflowTitleService`: title generation failures (`workflow_id` attached)
- `SummarizeWorkflowService`: summary generation failures (`workflow_id` attached)
- `UpdateToolCallApprovalsService`: tool call approval update failures (`workflow_id` attached)
- `Otel::CreateWorkflowService`: OpenTelemetry (OTel) workflow creation failures (`workflow_id` attached)
- `CodeReview::ReviewMergeRequestService`: code review start failures (`unit_primitive` attached)
- `CancelAssociatedPipelinesWorker`: pipeline cancellation failures

## Rate limiting

Both endpoints share the same limiter key.

| Endpoint | Limiter key | Threshold | Scope |
| --- | --- | --- | --- |
| `POST /api/v4/ai/duo_workflows/direct_access` | `duo_workflow_direct_access` | 50 req/min | per user |
| `GET /api/v4/ai/duo_workflows/list_tools` | `duo_workflow_direct_access` | 50 req/min | per user |

Violations return HTTP 429 with a `Retry-After` header.
No dedicated Prometheus counter tracks rate limit hits (see the gaps section above).

## Audit events

`IngestAuditEventsService` receives events from the GitLab Duo Workflow Service
by using gRPC, batches them, and enqueues `ProcessAuditEventsWorker`.
When AI audit event storage is off for the project or namespace and streaming is off
for the organization, the service does not enqueue the worker. The worker calls
`AuditEvents::AiAuditEvents::WriteService`, which:

1. Stores the events in ClickHouse when ClickHouse is enabled for analytics. With the
   `ai_audit_events_direct_clickhouse_insert` feature flag on, the worker inserts them directly
   through `AuditEvents::AiAuditEvents::ClickHouseIngest`. With the flag off, and for other callers
   such as the Claude Code transcript sync, they go through the Redis write buffer.
1. Stores the events in PostgreSQL when ClickHouse is not enabled for analytics.
1. Streams each event to configured audit event destinations.
1. Logs each event to `Gitlab::AuditJsonLogger`.

In PostgreSQL, a unique index on `(cloud_event_id, created_at)` makes retries idempotent.

## Key source files

| File | Role |
| --- | --- |
| `ee/app/services/audit_events/ai_audit_events/write_service.rb` | AI audit event persistence counters |
| `ee/app/services/ai/duo_workflows/concerns/workload_metrics.rb` | `duo_workflow_workload_completed` internal event |
| `ee/app/services/ai/duo_workflows/concerns/workflow_event_tracking.rb` | Session and execution internal events |
| `ee/app/services/ai/duo_workflows/code_review/observability.rb` | Code review error tracking and conditional logging |
| `ee/app/workers/ai/duo_workflows/update_workflow_status_event_worker.rb` | Triggers workload metrics on CI pipeline completion |
| `ee/lib/api/ai/duo_workflows/workflows.rb` | Public API. Rate limiting and vulnerability workflow event tracking |
| `ee/lib/api/ai/duo_workflows/workflows_internal.rb` | Internal API consumed by GitLab Duo Workflow Service and Executor |
| `ee/lib/ee/gitlab/application_rate_limiter.rb` | `duo_workflow_direct_access` rate limit definition (50 req/min) |
| `ee/config/events/` | Internal event definitions (`agent_platform_session_*`, `duo_workflow_*`) |
| `config/events/` | MCP internal event definitions (`*_mcp_tool_call`, `deny_mcp_server_access`, `register_oauth_dynamic_application`) |

---
stage: Agent Foundations
group: AI Catalog
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: AI Catalog agents as sub-agents of a custom flow
---

A custom flow can list AI Catalog agents in its `include` property.
A component claims those agents as sub-agents and delegates tasks to them.
For the user documentation, see [the custom flow YAML schema](../../user/duo_agent_platform/flows/custom_flows_schema.md).

The flow definition holds only the item ID and the version of each agent.
The GitLab Duo Agent Platform Service (DWS) gets the agent definitions from GitLab when the session starts, and again when it resumes.

The feature flag `ai_catalog_flow_agent_references` controls the feature for the project of the flow.

The CI/CD job of the session includes the flow definition.
When the `ai_catalog_fetch_flow_config` feature flag is enabled for the project of a custom flow, the job does not include it.
DWS then gets the flow definition from GitLab in the same request as the agent definitions.
When an instance uses its own DWS instead of the GitLab-hosted DWS, that DWS must report the `fetch_flow_config` capability.
If it does not, the job still includes the flow definition.
`Ai::DuoWorkflows::Runtimes::Ci` makes this check.
For the rollout of the flag, see [issue 639169](https://gitlab.com/gitlab-org/gitlab/-/work_items/639169).

## Save time and run time

GitLab checks the `include` entries two times:

- When a user saves the flow, `Ai::Catalog::Concerns::AgentReferences` calls
  `Ai::Catalog::Flows::ReferenceResolver`.
  The save fails with a message for each entry that cannot be used.
- When the session starts, DWS calls the endpoint in [Request](#request).
  `Ai::Catalog::ResolveWorkflowItemsService` checks each entry again, because an agent can change after the save.

Both paths use the same checks in `Ai::Catalog::Flows::ReferenceChecks`.

## Request

DWS sends this request through the client of the session:

```plaintext
GET /api/v4/ai/duo_workflows/workflows/:id/catalog_items
```

The endpoint accepts only requests that come through Workhorse.
DWS sends the request as a `RunHTTPRequest` action, and Workhorse adds the token of the run.
The endpoint is in `ee/lib/api/ai/duo_workflows/workflows_internal.rb`.

The endpoint returns these errors:

| Status | Service reason | Cause |
|--------|----------------|-------|
| `401 Unauthorized` | None | The request has no valid token. |
| `403 Forbidden` | None | The request did not come through Workhorse, or the user owns the workflow but cannot read it. |
| `404 Not Found` | None | The workflow does not exist, or another user owns it. |
| `404 Not Found` | `root_item_not_readable` | The flow was deleted, or the user cannot read it. |
| `422 Unprocessable Entity` | `missing_catalog_item_version` | The workflow does not run a saved AI Catalog flow. |
| `400 Bad Request` | Other | The service returned an error with a different reason. |

## Response

`Ai::Catalog::ResolveWorkflowItemsService` builds the response:

```json
{
  "schema_version": 1,
  "item": {
    "item_type": "flow",
    "item_id": "41",
    "version": "1.0.0",
    "name": "Triage flow",
    "description": "Sorts new issues.",
    "definition_kind": "inline",
    "definition": { "version": "v1", "environment": "ambient", "include": [], "components": [] },
    "sub_items": [
      {
        "item_type": "agent",
        "item_id": "123",
        "version": "1.2.0",
        "name": "Label checker",
        "description": "Checks the labels of an issue.",
        "definition_kind": "inline",
        "definition": { "prompt": "You check labels.", "toolset": ["get_issue"], "mcp_tools": [] }
      },
      {
        "item_type": "agent",
        "item_id": "124",
        "version": "2.0.0",
        "name": "Summary writer",
        "description": "Writes a summary of an issue.",
        "error": {
          "code": "visibility",
          "message": "Agent 'Summary writer' must be at least as visible as the flow that references it"
        }
      }
    ],
    "sub_items_skipped_reason": null
  }
}
```

- `definition` of the flow is the flow configuration that the user saved.
- `definition` of an agent comes from `Ai::Catalog::AgentDefinition`.
  `mcp_tools` is always empty.
- An agent that cannot be used has an `error` object instead of `definition_kind` and `definition`.
  When the code is `unknown_item`, the object has no `name` and no `description`.

Workhorse passes the response to DWS with no changes.
When you change the response in a way that an older DWS cannot read, increase `SCHEMA_VERSION`
in `ee/app/services/ai/catalog/resolve_workflow_items_service.rb`.

### Skipped sub-items

When the sub-agents are not available, `sub_items` is empty and `sub_items_skipped_reason` says why:

| Value | Cause |
|-------|-------|
| `feature_flag_disabled` | The `ai_catalog_flow_agent_references` feature flag is disabled for the project. |
| `beta_features_disabled` | `Gitlab::Llm::StageCheck.available?` returns `false` for the project. For example, GitLab Duo experiment and beta features are turned off, the project is in a personal namespace, or the top-level group has no `ai_catalog` license and no active GitLab Credits add-on. |

The flow then runs with no sub-agents.

### Error codes

`ReferenceChecks#refusal_code` returns the first check that fails, in this order:

| Code | Cause |
|------|-------|
| `unknown_item` | The agent does not exist, is not an agent, is deleted, or the user cannot read it. |
| `location` | The agent is private and in another project, is not public and in another top-level group, or a namespace restriction blocks it. |
| `visibility` | The agent is less visible than the flow. |
| `unknown_version` | The version does not exist or is not released. |

At run time, the service also returns `custom_agents_disabled` when the top-level group
of the flow's project has custom agents turned off.

## DWS

The DWS code is in
[`duo_workflow_service/agent_platform/v1/catalog/`](https://gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/-/tree/main/duo_workflow_service/agent_platform/v1/catalog)
in the `ai-assist` project:

- `fetch.py` sends the request. DWS reads only the `sub_items` with the `agent` item type.
- `errors.py` defines the errors.
- `sources/` and `items/` turn each sub-item into an agent that the supervisor can delegate to.

For the flow syntax, see
[Including AI Catalog Agents](https://gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/-/blob/main/docs/flow_registry/v1.md#including-ai-catalog-agents)
in the flow registry documentation.

The HTTP client tries the request again for `401`, `429`, and `5xx` status codes.
The errors that stop the session depend on the `ai_catalog_fetch_flow_config` feature flag.

When the flag is disabled, DWS gets only the agents from GitLab.
It stops the session with `CatalogAgentsUnavailableError` when it cannot use the agents:

| Cause | Message to the user |
|-------|---------------------|
| The request failed with `408`, `429`, or `5xx`, or the response body is not valid. | `This flow stopped because GitLab could not load the AI Catalog agents it uses. Try again.` |
| The request failed with a different status, or a sub-item has an `error` object. | `This flow stopped because it uses an AI Catalog agent that cannot be used. Check that the agent is published and that you have access to it.` |

When the flag is enabled, DWS gets the flow definition and the agents in one request.
`duo_workflow_service/agent_platform/v1/flows/fetched.py` raises these errors:

| Error | Cause | Message to the user |
|-------|-------|---------------------|
| `CatalogFlowUnavailableError` | The request failed with `404`, or the response has no flow definition. | `GitLab did not return the flow definition for this session. The GitLab instance might be too old to serve AI Catalog flows to the Duo Workflow Service, or the session has no saved flow.` |
| `FetchedFlowFetchError` | The request failed with a different status, or the response body is not an object. | `This session stopped because GitLab could not load its saved flow. Try again.` |
| `CatalogAgentsUnavailableError` | A sub-item has an `error` object, or an agent definition is not valid. | `This flow stopped because it uses an AI Catalog agent that cannot be used. Check that the agent is published and that you have access to it.` |
| `FetchedFlowDigestMismatchError` | The flow definition does not match the digest in the token of the session. | `The flow definition that this session received does not match the flow it was started for, so the session stopped.` |
| `FetchedFlowConfigError` | DWS cannot build a flow from the flow definition. | `The saved flow definition that GitLab returned for this session is not valid. Check the flow in the AI Catalog.` |

## Limits

Two sets of limits apply.

Reference limits are in `Ai::Catalog::Flows::ReferenceLimits`
(`ee/app/services/ai/catalog/flows/reference_limits.rb`).
`ReferenceResolver` applies them when a user saves the flow:

| Constant | Value |
|----------|-------|
| `MAX_REFERENCES_PER_KIND[:agent]` | 20 agents for each flow |
| `MAX_PAYLOAD_SIZE_PER_KIND[:agent]` | 112 KiB for the resolved agents |

The size limit comes from an earlier design that put the resolved agents in one CI/CD job variable.
Linux limits one environment variable to 128 KiB.
DWS now gets the agents from the `catalog_items` endpoint, so no CI/CD job variable holds them.

Session chain caps are in `Ai::FlowTriggers::CallerContext`
(`ee/app/services/ai/flow_triggers/caller_context.rb`).
These caps apply to sessions that other sessions start, not to sub-agents.
A sub-agent runs inside the session of its flow and starts no new session.

| Constant | Value |
|----------|-------|
| `MAX_TRIGGER_DEPTH` | 10 |
| `MAX_CHILD_WORKFLOWS_PER_PARENT` | 5 |
| `MAX_DESCENDANT_WORKFLOWS_PER_ROOT` | 30 |

The descendant cap counts sessions in all statuses.
The `X-Gitlab-Duo-Workflow-Id` header is one source of the parent session.
GitLab trusts the header only when the user can update that session.
For more information, see `gitlab-org/gitlab#630476` (confidential, visible only to GitLab team members).

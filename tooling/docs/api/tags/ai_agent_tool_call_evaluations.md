---
name: AI agent tool call evaluations
---
Use this API to check whether policies allow, require confirmation for, or deny a tool call
before an external agent runs it.

> [!note]
> The availability of this feature is controlled by a feature flag.
> While the feature flag is disabled, requests return `404 Not Found`.
> This feature is available for testing, but not ready for production use.

## History

- Endpoint to evaluate tool calls introduced in GitLab 19.7
  [with a feature flag](../../../../doc/administration/feature_flags/_index.md) named `ai_agent_tool_call_policies`.
  Disabled by default.

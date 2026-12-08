---
name: AI agent audit events
---
Use this API to send audit events for an external agent session in a project. Each request accepts
a batch of up to 500 events. GitLab validates the events and removes duplicates. GitLab stores or
streams the events only when storage or streaming of AI audit events is turned on.

> [!note]
> The availability of this feature is controlled by a feature flag.
> While the feature flag is disabled, requests return `404 Not Found`.
> This feature is available for testing, but not ready for production use.

## History

- Endpoint to send audit events for external agent sessions introduced in GitLab 19.3
  [with a feature flag](../../../../doc/administration/feature_flags/_index.md) named `ai_agent_session_tracking`.
  Disabled by default.
- Endpoint to send audit events for external agent sessions
  [enabled by default](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/261046) in GitLab 19.5.

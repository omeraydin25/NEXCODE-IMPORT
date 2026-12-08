---
name: AI agent sessions
---
Use this API to create, complete, and list external agent sessions in a project.

> [!note]
> The availability of this feature is controlled by a feature flag.
> While the feature flag is disabled, requests return `404 Not Found`.
> This feature is available for testing, but not ready for production use.

## History

- Endpoints to create, complete, and list external agent sessions introduced in GitLab 19.3
  [with a feature flag](../../../../doc/administration/feature_flags/_index.md) named `ai_agent_session_tracking`.
  Disabled by default.
- Endpoints to create, complete, and list external agent sessions
  [enabled by default](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/261046) in GitLab 19.5.

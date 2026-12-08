---
name: CI/CD triggers
external_docs: https://docs.gitlab.com/api/pipeline_triggers/
---
Use this API to [trigger pipelines](../../../../doc/ci/triggers/_index.md).

Creating, updating, and deleting pipeline trigger tokens share a rate limit for each user
(`pipeline_trigger_management_limit_per_user` application setting). The rate limit is behind a
feature flag named `rate_limit_pipeline_trigger_management`, disabled by default.

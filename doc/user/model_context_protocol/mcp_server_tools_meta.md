---
stage: Agent Foundations
group: Agent Execution
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
description: Reference for the GitLab MCP server meta tools.
title: GitLab MCP server meta tools
---

{{< details >}}

- Tier: Free, Premium, Ultimate
- Offering: GitLab.com, GitLab Self-Managed, GitLab Dedicated

{{< /details >}}

> [!warning]
> To provide feedback on this feature, leave a comment on [issue 630189](https://gitlab.com/gitlab-org/gitlab/-/issues/630189).

These tools are part of the `meta` [toolset](mcp_server.md#select-tool-groups-toolsets).
Use them to get information about the GitLab MCP server, such as its version.

For a list of all tools, see [GitLab MCP server tools](mcp_server_tools.md).

## `get_mcp_server_version`

{{< history >}}

- [Introduced](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/200105) in GitLab 18.3.
- Changed from [beta](../../policy/development_stages_support.md#beta) to [generally available](../../policy/development_stages_support.md#generally-available) in GitLab 19.5.

{{< /history >}}

Returns the current version of the GitLab MCP server.

Example:

> What version of the GitLab MCP server am I connected to?

---
title: Read wiki pages with MCP
tier: [ Free, Premium, Ultimate ]
offering: [ gitlab_com, self_managed, gitlab_dedicated ]
stage: agent_foundations
documentation_link: "../../../user/model_context_protocol/mcp_server_tools/"
work_item: https://gitlab.com/gitlab-org/gitlab/-/work_items/586956
categories: [ Agent Tools ]
co_create: true
weight: 70
---

In previous versions of GitLab, your agent could list wiki pages through the GitLab MCP server, but not read them. Now [`get_wiki_page`](../../../user/model_context_protocol/mcp_server_tools_wikis.md#get_wiki_page) returns a page's title, content, and URL, so your agent can answer from your wiki instead of you pasting it in.

Thank you to [Priyansh Garg](https://gitlab.com/priyansh3133) for this contribution!

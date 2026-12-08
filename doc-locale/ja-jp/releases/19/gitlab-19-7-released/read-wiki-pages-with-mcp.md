---
title: MCPでWikiページを読む
tier: [ Free, Premium, Ultimate ]
offering: [ gitlab_com, self_managed, gitlab_dedicated ]
stage: agent_foundations
documentation_link: "../../../user/model_context_protocol/mcp_server_tools/"
work_item: https://gitlab.com/gitlab-org/gitlab/-/work_items/586956
categories: [ Agent Tools ]
co_create: true
weight: 70
---

以前のバージョンのGitLabでは、エージェントはGitLab MCPサーバーを通じてWikiページの一覧を表示することはできましたが、読み取ることはできませんでした。現在は[`get_wiki_page`](../../../user/model_context_protocol/mcp_server_tools.md#get_wiki_page)がページのタイトル、コンテンツ、URLを返すため、エージェントがWikiから回答できるようになり、手動でコピー&ペーストする必要がなくなりました。

このコントリビューションをいただいた[Priyansh Garg](https://gitlab.com/priyansh3133)さんに感謝します！

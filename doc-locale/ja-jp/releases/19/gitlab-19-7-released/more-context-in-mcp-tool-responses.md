---
title: MCPツールレスポンスのコンテキスト強化
tier: [ Free, Premium, Ultimate ]
offering: [ gitlab_com, self_managed, gitlab_dedicated ]
stage: agent_foundations
documentation_link: "../../../user/model_context_protocol/mcp_server_tools/"
work_item: https://gitlab.com/gitlab-org/gitlab/-/work_items/640194
categories: [ Agent Tools ]
weight: 60
---

以前のバージョンのGitLabでは、4つのMCPサーバーツールがエージェントに必要なコンテキストを返していませんでした。現在はそれらが返されるようになりました。

- [`get_vulnerability`](../../../user/model_context_protocol/mcp_server_tools.md#get_vulnerability)（GitLab Ultimate）は、却下理由、状態コメント、および脆弱性を確認または却下したユーザーを返すようになりました。これにより、エージェントは誤検出と許容済みリスクを区別できます。
- [`get_duo_session`](../../../user/model_context_protocol/mcp_server_tools.md#get_duo_session)および[`list_duo_sessions`](../../../user/model_context_protocol/mcp_server_tools.md#list_duo_sessions)は、セッションの起点となったマージリクエストまたは作業アイテムを返すようになりました。これにより、エージェントは自由記述形式のゴールを解析する必要がなくなります。
- [`list_duo_agents_and_flows`](../../../user/model_context_protocol/mcp_server_tools.md#list_duo_agents_and_flows)は、各フローのトリガーを含めることができるようになりました。これにより、エージェントは手動で重複セッションを開始する前に、フローがすでにイベントで起動するかどうかを確認できます。

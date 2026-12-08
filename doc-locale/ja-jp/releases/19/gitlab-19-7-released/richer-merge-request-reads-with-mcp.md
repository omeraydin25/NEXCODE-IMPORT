---
title: MCPによるマージリクエストの読み取りの強化
tier: [ Free, Premium, Ultimate ]
offering: [ gitlab_com, self_managed, gitlab_dedicated ]
stage: agent_foundations
documentation_link: "../../../user/model_context_protocol/mcp_server_tools/"
work_item: https://gitlab.com/gitlab-org/gitlab/-/work_items/639870
categories: [ Agent Tools ]
co_create: true
weight: 50
---

以前のバージョンのGitLabでは、`list_merge_requests`はタイトル、状態、ブランチ名などの基本的な詳細のみを返し、レビュアー、ラベル、ドラフト状態、タイムスタンプは含まれていませんでした。また、`get_merge_request`もレビュアー、ラベル、マージ状態を返しませんでした。レビュアーが割り当てられていないマージリクエストを一覧表示するコミュニティコントリビューショントラッカーは、その詳細を取得するために追加のAPI呼び出しにフォールバックする必要がありました。

現在、[`get_merge_request`](../../../user/model_context_protocol/mcp_server_tools.md#get_merge_request)はレビュアー、ラベル、詳細なマージ状態を返し、[`list_merge_requests`](../../../user/model_context_protocol/mcp_server_tools.md#list_merge_requests)はレビュアー、ラベル、ドラフト状態、タイムスタンプを返します。また、`list_merge_requests`をフィルタリングして、レビュアーが割り当てられていないマージリクエストを検索することもできます。

このコントリビューションを提供してくださった[Aryan Rajput](https://gitlab.com/aryan105825)さんに感謝します！

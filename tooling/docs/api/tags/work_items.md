---
name: Work items
external_docs: https://docs.gitlab.com/user/work_items/
---
Use this API to manage [work items](../../../../doc/user/work_items/_index.md) in a project, a group,
or a namespace. Work items are the core elements for planning and tracking work, and cover
[types](../../../../doc/user/work_items/_index.md#work-item-types) such as issues, tasks, and epics.

Alongside the work items themselves, you can retrieve their children, linked items, linked resources,
notes, discussions, emoji reactions, email participants, and the current user's to-do items.
You can also list their closing and related merge requests, related branches, and feature flags.

By default, responses include only the `id`, `iid`, `global_id`, and `title` of each work item.
Use the `fields` and `features` parameters to request more attributes.

> [!note]
> The availability of these endpoints is controlled by the `work_item_rest_api` feature flag.
> For more information, see the history.
> If the flag is disabled, every endpoint except the list endpoints returns `404 Not Found`.

This API is in [beta](../../../../doc/policy/development_stages_support.md#beta).
To share feedback, use [issue 639137](https://gitlab.com/gitlab-org/gitlab/-/work_items/639137).

## Pagination

Collection endpoints use [keyset pagination](../../../../doc/api/rest/_index.md#keyset-based-pagination).

Some collections stop paging after about 10,000 records.
The last page before that limit still returns the `X-Next-Cursor` and `Link` headers.
The next request returns `400 Bad Request` with the message `cursor is past the paging limit`.
This error means more records exist past the limit, not that you reached the end of the collection.
To read every work item, sort by `created_at`, `updated_at`, `title`, `due_date`, `relative_position`, or `weight`.

The limit applies to every other work item sort.
It also applies to emoji reactions, email participants, closing merge requests, related merge requests,
related branches, linked resources, to-do items, and feature flags.
No parameter gets past it.

## History

- Endpoints to list and get work items [introduced](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/223591)
  as an [experiment](../../../../doc/policy/development_stages_support.md#experiment) in GitLab 18.10
  [with a feature flag](../../../../doc/administration/feature_flags/_index.md) named `work_item_rest_api`.
  Disabled by default.
- Endpoints to create and delete work items added in GitLab 18.11.
- Endpoint to update work items added in GitLab 19.0.
- Endpoint to list work items can also be enabled with the `work_item_rest_api_index` feature flag
  in GitLab 19.1. Disabled by default.
- Endpoints to list emoji reactions, children, email participants, linked items, linked resources,
  and notes added in GitLab 19.1.
- Endpoint to list work items no longer behind a feature flag in GitLab 19.2.
  Feature flag `work_item_rest_api_index` [removed](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/243015).
- Endpoints to list the current user's to-do items and discussions added in GitLab 19.2.
- Endpoints to add a child, to list closing and related merge requests, and to list feature flags
  added in GitLab 19.3.
- Endpoints to remove and reorder children, get a discussion, get and create notes, and list related
  branches added in GitLab 19.4.
- Endpoints to create and resolve discussions, and to manage the notes in a discussion, added in GitLab 19.5.
- Endpoints to update and delete notes added in GitLab 19.6.
- [Enabled on GitLab.com, GitLab Self-Managed, and GitLab Dedicated](https://gitlab.com/gitlab-org/gitlab/-/work_items/588874)
  in GitLab 19.7.
- Endpoints with a paging limit
  [return a cursor](https://gitlab.com/gitlab-org/gitlab/-/work_items/635479) at the limit
  that leads to `400 Bad Request` in GitLab 19.7.
- [Changed](https://gitlab.com/gitlab-org/gitlab/-/work_items/644752) from experiment to
  [beta](../../../../doc/policy/development_stages_support.md#beta) in GitLab 19.7.

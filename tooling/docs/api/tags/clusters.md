---
name: Clusters
external_docs: https://docs.gitlab.com/api/instance_clusters/
---
> [!warning]
> These certificate-based cluster endpoints were [deprecated](https://gitlab.com/groups/gitlab-org/configure/-/work_items/8)
> in GitLab 14.5.

Use this API to manage and discover the certificate-based Kubernetes clusters of an
[instance](../../../../doc/user/instance/clusters/_index.md), a
[group](../../../../doc/user/group/clusters/_index.md), or a
[project](../../../../doc/user/project/clusters/_index.md). Connecting a cluster to a group or an
instance lets you use the same cluster across multiple projects.

Instance endpoints require administrator access. Group and project endpoints require the Maintainer
or Owner role.

To delete a cluster returned by the discovery endpoint, use the group or project cluster delete
endpoint for its type. Pass the cluster `id` as `cluster_id`, and the URL-encoded group or project
path as `id`. The path is the key the cluster is listed under in the discovery response, for example
`my-clusters-group/project1-with-cluster`.

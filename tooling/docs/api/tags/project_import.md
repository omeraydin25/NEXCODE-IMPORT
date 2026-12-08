---
name: Project import
external_docs: https://docs.gitlab.com/api/project_import_export/
---
Use this API to [import repositories from external sources](../../../../doc/user/import/_index.md)
and to [migrate a project](../../../../doc/user/project/settings/import_export.md) between
GitLab instances.

If you first migrate the parent group structure with the
[group import and export API](../../../../doc/api/group_import_export.md), you can preserve
relationships that span the group, such as connections between project issues and group epics.
After an import, use the [project-level CI/CD variables API](../../../../doc/api/project_level_variables.md)
to restore CI/CD variables. You must still migrate your
[container registry](../../../../doc/user/packages/container_registry/_index.md) over a series of
Docker pulls and pushes, and re-run any CI/CD pipelines to retrieve build artifacts.

The project relations export endpoints are used by the destination instance during
[group migration by direct transfer](../../../../doc/user/group/import/_index.md) to migrate a
project structure, and you don't usually need to call them yourself. In this context, a relation is
an exportable item such as a merge request, including any related items such as a label.

> [!note]
> User contribution mapping is not supported when you import projects to a
> [personal namespace](../../../../doc/user/namespace/_index.md#types-of-namespaces). All
> contributions are assigned to the personal namespace owner and cannot be reassigned.

When you import from GitHub with `continuous_sync`, GitLab keeps using the personal access token
after the import to update the project. The token cannot be refreshed, so updates stop when it
expires. Use a token with no expiration, or a long one. The token must also be able to create a
webhook on the GitHub repository, so that GitHub can send changes to GitLab:

- A classic token with the `repo` or `admin:repo_hook` scope.
- A fine-grained token with read and write access to webhooks. The GitHub importer supports only
  classic tokens, so other import stages might fail with a fine-grained token. For a repository in
  an organization, set the organization as the resource owner of the token. Otherwise, GitHub
  returns `404` for every request.

If GitHub does not allow GitLab to create the webhook, the import still succeeds, and the project
stays connected to GitHub without a webhook. The import response and the import status do not
report the missing webhook. To check, view the webhooks in the GitHub repository settings. Changes
then reach GitLab when GitLab checks GitHub, about every
30 minutes, and in the final update when updates are stopped.

If GitHub keeps rejecting the token, for example because it expired or was revoked, GitLab
disconnects the project from GitHub. To reconnect it, restore GitHub updates with a new token. The
new token can belong to a different GitHub account, but it must read the same GitHub repository.

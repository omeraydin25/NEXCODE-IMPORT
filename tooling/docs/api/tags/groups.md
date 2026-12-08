---
name: Groups
external_docs: https://docs.gitlab.com/api/groups/
---
Use this API to view and manage [groups](../../../../doc/user/group/_index.md) and the resources they contain, including:

- Group settings, members, and security settings.
- [Group issues](../../../../doc/user/project/issues/_index.md) and issue statistics.
- [Markdown uploads](../../../../doc/security/user_file_uploads.md) referenced in epics or wiki pages.
- Bulk [reassignment of placeholder users](../../../../doc/user/import/mapping/reassignment.md#request-reassignment-by-using-a-csv-file) after an import.

Endpoint responses might vary based on the [permissions](../../../../doc/user/permissions.md)
of the authenticated user in the group. If a user isn't a member of a private group, requests to
that group return a `404 Not Found` status code.

Every call to the group security settings endpoints must be authenticated.

For project members, use the [project members API](../../../../doc/api/project_members.md).

Placeholder reassignment endpoints require the Owner role for the group. User contribution mapping is
not supported when you import projects to a personal namespace. In that case, all contributions are
assigned to the personal namespace owner and they cannot be reassigned.

Markdown uploads are rate limited for each user. By default, you can upload 10,240 MB of files in a
24-hour window that starts with your first upload. Uploads to all projects and groups count toward
the limit, including uploads in the UI and with the GraphQL API. Administrators can change the limit
with the `markdown_upload_limit_megabytes_per_day` application setting. After you reach the limit,
you receive `429 Too Many Requests`. The rate limit is behind a feature flag named
`markdown_uploads_rate_limit_enforce`, disabled by default. While the feature flag is disabled,
uploads over the limit are logged but not blocked.

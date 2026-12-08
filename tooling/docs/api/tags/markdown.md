---
name: Markdown
external_docs: https://docs.gitlab.com/api/markdown/
---
Use this API to render [Markdown](../../../../doc/user/markdown.md) content as HTML.

All requests to this API must be [authenticated](../../../../doc/api/rest/authentication.md).
If you use an access token, it must have the `api` or `read_api` scope. If you use a fine-grained
personal access token, it must have the **Render** permission for the **Markdown** resource.

Required authentication is behind a feature flag named `authenticate_markdown_api`, enabled by default.

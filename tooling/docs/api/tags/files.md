---
name: Files
external_docs: https://docs.gitlab.com/api/repository_files/
---
Use this API to manage [repository files](../../../../doc/user/project/repository/_index.md).
You can also [configure rate limits](../../../../doc/rate_limits/api/repository-files.md)
for this API.

Personal access tokens with the `api` scope have read-write access to repository files. Tokens with
the `read_api` or `read_repository` scope have read access.

The `HEAD` file metadata, blame, and raw file endpoints do not return `X-Gitlab-Content-Sha256` for
files larger than 300 MiB. This size limit is behind a feature flag named
`files_api_content_sha_size_cap`, disabled by default. The limit is fixed and does not change with the
fast Gitaly call timeout. Where available, use `X-Gitlab-Blob-Id` to identify the Git blob instead.
With `lfs=true` on an LFS pointer, the raw endpoint serves the LFS object without these metadata
headers. The blob ID identifies the pointer, not the LFS content.

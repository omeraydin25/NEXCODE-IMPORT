---
title: Package Metadata Database moves to Cloudflare R2
tier: [ Ultimate ]
offering: [ gitlab_com, self_managed, gitlab_dedicated ]
stage: software_supply_chain_security
documentation_link: "../../../user/application_security/detect/package-metadata-database/#instances-with-internet-access"
work_item: https://gitlab.com/groups/gitlab-org/-/work_items/23040
categories: [ Software Composition Analysis ]
level: secondary
---

GitLab moved the Package Metadata Database v3 data from Google Cloud Storage to Cloudflare R2.
Instances that read v3 data still request it from the distribution service, which now
returns download links on Cloudflare R2. The data and synchronization do not change.

GitLab reads v3 data for:

- Malware advisories, from GitLab 19.3.
- Licenses, from GitLab 19.4.
- Security advisories, from GitLab 19.7.

Earlier GitLab versions, and CVE enrichment on all versions, still download from `storage.googleapis.com`.

The move affects only instances that restrict outbound traffic. If yours does, allow
`852e9d53d0f8adbd9205389356f2303d.r2.cloudflarestorage.com`. For offline instances, allow it on
the machine that downloads the data. If the host is blocked, the data stops updating. To verify,
[check when each dataset last synchronized](../../../user/application_security/detect/package-metadata-database.md#check-when-a-dataset-last-synchronized).

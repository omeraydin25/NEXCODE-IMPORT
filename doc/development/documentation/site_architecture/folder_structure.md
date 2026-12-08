---
stage: none
group: unassigned
info: For assistance with this Style Guide page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments-to-other-projects-and-subjects>.
title: Folder structure for documentation
---

The GitLab documentation is separated by top-level audience folders:

- [`user`](https://gitlab.com/gitlab-org/gitlab/tree/master/doc/user)
- [`administration`](https://gitlab.com/gitlab-org/gitlab/-/tree/master/doc/administration)
- [`development`](https://gitlab.com/gitlab-org/gitlab/-/tree/master/doc/development)
  (for contributors)

We also tend to follow the structure of the GitLab user interface or API.

Our goal is to have a clear hierarchical structure with meaningful URLs like
`docs.gitlab.com/user/project/merge_requests/`. With this pattern, you can
immediately tell that you are navigating to user-related documentation about
project features, specifically about merge requests. Our site's paths match
those of our repository, so the clear structure also makes documentation easier
to update.

Put files for a specific product area into the related folder:

| Directory             | Contents |
|:----------------------|:---------|
| `doc/user/`           | Documentation for users. Anything that can be done in the GitLab user interface goes here, including usage of the `/admin` interface. |
| `doc/administration/` | Documentation that requires the user to have access to the server where GitLab is installed. Administrator settings in the GitLab user interface are under `doc/administration/`. |
| `doc/api/`            | Documentation for the API. |
| `doc/development/`    | Documentation related to the development of GitLab, whether contributing code or documentation. Related process and style guides should go here. |
| `doc/legal/`          | Legal documents about contributing to GitLab. |
| `doc/install/`        | Instructions for installing GitLab. |
| `doc/update/`         | Instructions for updating GitLab. |
| `doc/tutorials/`      | Tutorials for how to use GitLab. |
| `doc/subscriptions/`  | Documentation about subscriptions and billing, including choosing a plan, managing a subscription, seats and billing accounts, and how features generally consume GitLab Credits. For feature-specific billing, add the documentation in the respective feature's folder. |
| `doc/topics/`         | Topics that span several features, such as Git, Auto DevOps, and offline GitLab. |

For rules about naming files and directories, see [files and folders](../styleguide/files-and-folders.md).

## Avoid duplication when possible

When possible, do not include the same information in multiple places.
Link to a single source of truth instead.

For example, if you have code in a repository other than the [primary repositories](https://gitlab.com/gitlab-org/technical-writing/docs-gitlab-com/-/blob/main/doc/architecture.md),
and documentation in the same repository, you can keep the documentation in that repository.

Then you can either:

- Publish it to <https://docs.gitlab.com>.
- Link to it from <https://docs.gitlab.com> by adding an entry in the global navigation.

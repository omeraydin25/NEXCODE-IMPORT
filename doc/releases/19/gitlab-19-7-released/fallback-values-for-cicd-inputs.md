---
title: Fallback values for CI/CD inputs
stage: verify
level: secondary
tier: [ Free, Premium, Ultimate ]
offering: [ gitlab_com, self_managed, gitlab_dedicated, gitlab_dedicated_for_government ]
documentation_link: "../../../ci/inputs/#default"
work_item: "https://gitlab.com/gitlab-org/gitlab/-/work_items/578504"
categories: [ Pipeline Composition ]
weight: 50
---

In previous versions of GitLab, when an input or [component context](../../../ci/components/_index.md#use-component-context-in-components)
value was empty, you couldn't fall back to another value.
For example, components included from a branch or commit SHA have an empty component version,
so you couldn't use the version in image tags.

Now you can use the `default` interpolation function to replace an empty value with a fallback.
The fallback can be a fixed string, another input, or a component context field.
Chain it to try several values in order, like a user-provided tag, then the released version, then the commit SHA.

Component authors can test unreleased versions and make inputs optional, without workarounds.

---
title: Search test results across pipeline jobs
stage: verify
level: secondary
co_create: true
tier: [ Free, Premium, Ultimate ]
offering: [ gitlab_com, self_managed, gitlab_dedicated ]
documentation_link: "../../../ci/testing/unit_test_reports/#search-test-results-in-a-pipeline"
work_item: "https://gitlab.com/gitlab-org/gitlab/-/issues/213691"
categories: [ Code Testing and Coverage ]
weight: 50
---

In previous versions of GitLab, you couldn't search test results across the jobs in a pipeline.
To find a specific test case, you had to open each job's test suite and search in the browser.
For pipelines with many parallel test jobs, you often didn't know which job ran the test, so the search was slow.

Now you can search test results by part of a test name or class from the **Tests** tab in the pipeline details.
Search from the summary view to see matches from every job, with each match's job, status, and duration in one list.
To search only one job, select its test suite before you search.
To expand the search to every job, select **Search all jobs**.

Thanks to [Saurav Kumar](https://gitlab.com/arcesium-kumsaura) for this community contribution!

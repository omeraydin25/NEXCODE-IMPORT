---
stage: none
group: unassigned
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
description: GitLab development guidelines - Techniques that sped up slow test files.
title: Speed up a slow test file
---

These techniques sped up slow RSpec files in `gitlab-org/gitlab`.
Read them before you work on a [slow-file issue](unhealthy_tests.md#slow-file-issues),
or give them to the AI agent that does the work.
Most have a merged example with its measured result.
The details of each technique are in [Testing best practices](best_practices.md#test-slowness).

A backend test file is slow when it averages more than 5 minutes on the default branch.
The [test file runtime dashboard](https://dashboards.gitlab.net/d/dx-test-file-runtime-overview/dx3a-test-file-runtime-overview?orgId=1&from=now-7d&to=now&timezone=browser&var-project=gitlab-org%2Fgitlab&var-run_type=$__all&var-pipeline_type=default_branch_pipeline&var-group=All) (internal) lists the slowest files in CI, and you can filter it by file path.

## Measure first

Profile the file before you change it, and again after:

```shell
FPROF=1 RD_PROF=1 bin/rspec <your_slow_spec>
FDOC=1 bin/rspec <your_slow_spec>
bin/rspec --profile 20 <your_slow_spec>
```

Use the output to pick a technique:

| The profile shows | Try |
|-------------------|-----|
| `FPROF=1`: a factory created hundreds of times | [Create shared records once](#create-shared-records-once) or [Skip records the test never reads](#skip-records-the-test-never-reads) |
| `RD_PROF=1`: most of the time in `before` and `let` | [Create shared records once](#create-shared-records-once) |
| `FDOC=1`: examples that create records but run no database queries | Use `build` or `build_stubbed` instead of `create` |
| `--profile`: many slow examples with the same setup | [Check more in each example](#check-more-in-each-example) |
| One slow call in every example | [Stub slow calls the test does not check](#stub-slow-calls-the-test-does-not-check) |

When the profile shows more than one of these, start with the one that takes the most time.

Local timings vary between runs and seeds.
Compare CI job times when you can and put the before and after numbers in the merge request.

## Keep the change safe

Before you push, check the change against [Keep a speed-up safe](best_practices.md#keep-a-speed-up-safe).
It covers keeping every assertion at full strength, not skipping or deleting examples, not inventing RSpec metadata tags, and running the file in random order.

## Techniques

### Create shared records once

Use this when the same records are built for every example and no example changes them.
Move them to `let_it_be` or `before_all`.
This includes members: add them once in `before_all`, not in each example.
See [Assigning members through the factory](best_practices.md#assigning-members-through-the-factory).
When examples change a record, use `let_it_be_with_reload`, which reloads it in each example.
Use `let_it_be_with_refind` when the record caches values in instance variables, for example with `strong_memoize`.
It loads a new instance for each example, so those values do not carry over.

- Example: [merge request 268151](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/268151)
  took a 249-example spec from 8 to 10 minutes to under 1 minute in CI.
- Example: [merge request 267910](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/267910)
  drew routes once per example group in `before_all` instead of reloading them twice per example,
  and restored them in `after(:all)`. The file got about 90% faster in CI.
- Watch out: `let_it_be` does not work in examples tagged `:delete`, which use the delete cleaner strategy.
  `let_it_be` also must not depend on a `let` or `before` block. See
  [When not to convert `let` to `let_it_be`](best_practices.md#when-not-to-convert-let-to-let_it_be)
  and [`let_it_be` must not depend on a before block](best_practices.md#let_it_be-must-not-depend-on-a-before-block).
- Watch out: `before_all` rolls back only the database. If examples write to a Git
  repository, give them their own project, or reset the branches they change before each example.

### Check more in each example

Use this when many examples build the same setup only to check one more thing.
Combine them into one example with `:aggregate_failures`, or check every row of a
table in one example. Keep every assertion.
`:aggregate_failures` still reports every failed assertion, not only the first.

- Example: [merge request 268144](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/268144)
  cut the search visibility specs from 124 to 61 minutes of `rspec-ee unit` time per pipeline.
- Example: [merge request 258551](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/258551)
  combined `:js` feature examples that loaded the same page in the same state,
  from 11.3 to 4.7 minutes in CI.
- Watch out: keep examples that select something or change state separate.

### Stub slow calls the test does not check

Use this when the profile shows time in code the test does not assert on, such as a
network call or mail rendering.

- Example: [merge request 271431](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/271431)
  stubbed a registry API check that spent about 5 seconds per example retrying a refused connection.
- See [Mock expensive external operations](best_practices.md#mock-expensive-external-operations).

### Skip records the test never reads

Use this when factories create repositories, projects, or associated records that no
example uses.

- Example: [merge request 268343](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/268343)
  stopped the Geo registry shared examples from creating replicated records,
  from 4,177 to 976 seconds per full run.
- Add `:repository` only when the test reads Git data. Each one adds a few tenths of a second.
  For traits with smaller repositories, see [Repositories](best_practices.md#repositories).
- Add `:skip_diff_creation` to `create(:merge_request)` when the test does not read diffs.

### Remove examples that run elsewhere

Use this when a shared example or a feature flag runs the same checks twice.
Before you remove an example, find the spec that makes the same assertions.

- Example: [merge request 266232](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/266232)
  removed a feature flag and its flag-off examples,
  which cut `user_sees_pipelines_spec.rb` by about 40% in CI.

### Move browser checks to frontend tests

Use this when a `:js` feature example only checks what the page shows, and the page gets
its data from an API. Move those checks to a
[frontend integration test](testing_levels.md#frontend-integration-tests) with mocked API
responses, and keep the feature spec for the full user flow.

- Example: [merge request 274602](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/274602)
  moved most of the job page feature spec to frontend integration tests.
  The feature spec went from 6 minutes 51 seconds to 1 minute 16 seconds.
- Watch out: this cuts RSpec time but adds Jest time. Count both.

### Split the file, if it is still slow

If the file still averages more than 5 minutes after the techniques above,
follow [Fix a slow file](unhealthy_tests.md#fix-a-slow-file).
Splitting shortens the longest `rspec` job. It does not reduce total CI time.

## A file that combined these

`ee/spec/models/ee/project_spec.rb` went from a 10.6-minute median to 4.5 minutes on
the default branch over 12 merge requests, without a split.
Most of them created shared records once.
One cut 3,146 examples to 297 by checking each feature once,
and one dropped repositories the examples never read.
Two made shared test setup cheaper: the Geo node setup and `:small_repo`.
GitLab team members can read the summary in this confidential issue:
`https://gitlab.com/gitlab-org/quality/test-failure-issues/-/work_items/46050#note_4338039431`

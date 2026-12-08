# Testing conventions for `ee/spec/services/ee/search/`

These specs cover search result visibility and confidentiality for the Global Search
group. They are slow, they appear regularly in the Developer Experience slow-test
triage report, and remediation issues are filed against them.

How to respond to one of those issues is documented for the whole suite in
[Fix a slow file](../../../../../doc/development/testing_guide/unhealthy_tests.md#fix-a-slow-file):
splitting a file does not fix it, because the same tests still run and the total CI
time stays the same.

This file keeps only what is specific to this directory.

## Worked example: this directory

This directory is what those conventions exist to prevent. Its files were split
and moved repeatedly, each change reasonable on its own, and no single file in the
set looks alarming today. Across the six triage reports to 2026-09-07 the published
top-30 total stayed flat while this group's share of it grew.

[Issue 628106](https://gitlab.com/gitlab-org/gitlab/-/issues/628106) holds the file
counts, runtimes and per-report figures behind that. They change every week, so this
file does not repeat them.

## Write visibility and confidentiality specs

Most of the time in these specs goes into setting up and indexing data, not into the
searches. To keep new specs fast, set up each project or group setting once and check
every membership against it:

- Include the `with search visibility users` shared context. It creates a user for each
  membership once per file.
- Group the permission table by setting with `access_cases_by_setting`, which the
  permission table shared contexts provide, so the `search respects visibility` and
  `search respects confidentiality` shared examples check every membership in one example:

  ```ruby
  include_context 'with search visibility users'

  where(:project_level, :feature_access_level, :access_cases) do
    access_cases_by_setting(permission_table_for_guest_feature_access)
  end

  with_them do
    it_behaves_like 'search respects visibility'
  end
  ```

- Leave indexing to the shared examples. They index after they update the project and
  group settings, so an `ensure_elasticsearch_index!` in the spec's own `before` block is
  usually repeated work.

Keep one row per example with `:membership, :admin_mode, :expected_count` only when the
test data depends on the row's user, for example a confidential note that the user wrote.

## Related documentation

- [Unhealthy tests](../../../../../doc/development/testing_guide/unhealthy_tests.md)
  covers flaky and slow tests across the whole suite, including how to fix a slow file.
- [Testing best practices](../../../../../doc/development/testing_guide/best_practices.md)
  has general guidance for writing fast tests.

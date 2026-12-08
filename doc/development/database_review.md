---
stage: Data Access
group: Database Frameworks
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: Database Review Guidelines
---

This page is specific to database reviews. Refer to our
[code review guide](code_review.md) for broader advice and best
practices for code review in general.

## General process

A database review is required for:

- Changes that touch the database schema or perform data migrations,
  including files in:
  - `db/`
  - `lib/gitlab/background_migration/`
- Changes to the database tooling. For example:
  - migration or ActiveRecord helpers in `lib/gitlab/database/`
  - load balancing
- Changes that produce SQL queries that are beyond the obvious. It is
  generally up to the author of a merge request to decide whether or
  not complex queries are being introduced and if they require a
  database review.
- Changes in Service Data metrics that use `count`, `distinct_count`, `estimate_batch_distinct_count`, and `sum`.
  These metrics could have complex queries over large tables.
  See the [Analytics Instrumentation Guide](https://handbook.gitlab.com/handbook/product/product-processes/analytics-instrumentation-guide/)
  for implementation details.
- Changes that use [`update`, `upsert`, `delete`, `update_all`, `upsert_all`, `delete_all`, or `destroy_all`](#preparation-when-using-bulk-update-operations)
  methods on an ActiveRecord object.

A database reviewer is expected to look out for overly complex
queries in the change and review those closer. If the author does not
point out specific queries for review and there are no overly
complex queries, it is enough to concentrate on reviewing the
migration only.

### Required

You must provide the following artifacts when you request a ~database review.
If your merge request description does not include these items, the review is reassigned back to the author.

#### Migrations

If new migrations are introduced, database reviewers must review the output of both migrating (`db:migrate`)
and rolling back (`db:rollback`) for all migrations.

We have automated tooling for
[GitLab](https://gitlab.com/gitlab-org/gitlab) (provided by the
[`db:check-migrations`](database/dbcheck-migrations-job.md) pipeline job) that provides this output in the CI job logs.
It is not required for the author to provide this output in the merge request description,
but doing so may be helpful for reviewers. The bot also checks that migrations are correctly
reversible.

#### Queries

If new queries have been introduced or existing queries have been updated, you are required to provide:

- [Query plans](#query-plans) for each raw SQL query included in the merge request along with the link to the query plan following each raw SQL snippet.
- [Raw SQL](#raw-sql) for all changed or added queries (as translated from ActiveRecord queries).
  - In case of updating an existing query, the raw SQL of both the old and the new version of the query should be provided together with their query plans.

Refer to [Preparation when adding or modifying queries](#preparation-when-adding-or-modifying-queries) for how to provide this information.

### Roles and process

A merge request **author**'s role is to:

- Decide whether a database review is needed.
- If database review is needed, add the `~database` label.
- [Prepare the merge request for a database review](#how-to-prepare-the-merge-request-for-a-database-review).
- Provide the [required](#required) artifacts prior to submitting the MR.

A database **reviewer**'s role is to:

- Ensure the [required](#required) artifacts are provided and in the proper format. If they are not, reassign the merge request back to the author.
- Perform a first-pass review on the MR and suggest improvements to the author.
- Don't block the merge request on a problem that it doesn't add or make worse.
  Mention the problem, and suggest a follow-up issue.
- Once satisfied, relabel the MR with ~"database::reviewed", approve it, and
  request a review from the database **maintainer** suggested by Reviewer
  Roulette. In the approval note, list what you checked, for example the SQL,
  the plans on the worst-case keys, and the effect of table growth.

A database **maintainer**'s role is to:

- Perform the final database review on the MR.
- Discuss further improvements or other relevant changes with the
  database reviewer and the MR author.
- Finally approve the MR and relabel the MR with ~"database::approved"
- Merge the MR if no other approvals are pending or pass it on to
  other maintainers as required (frontend, backend, documentation).

If a database reviewer or maintainer can't decide a question,
they ask another database maintainer in the thread or in the `#database_maintainers` Slack channel.
If the database maintainer who opened a blocking thread isn't available,
they ask another available database maintainer to decide the thread.
A blocking database thread stays open until a database maintainer agrees with the resolution in the thread.

### Distributing review workload

Review workload is distributed using [reviewer roulette](code_review.md#reviewer-roulette)
([example](https://gitlab.com/gitlab-org/gitlab-foss/-/merge_requests/25181#note_147551725)).
The MR author should request a review from the suggested database
**reviewer**. When they sign off, they hand over to
the suggested database **maintainer**.

If reviewer roulette didn't suggest a database reviewer & maintainer,
make sure you have applied the `~database` label and rerun the
`danger-review` CI job, or pick someone from the
[`@gl-database` team](https://gitlab.com/groups/gl-database/-/group_members).

#### When to request a database review

If the merge request also needs a backend review, request the database review after the backend
reviewer approves.
You don't need to wait for the backend maintainer.
Backend feedback can change the code, which may then need another database review round, and
database review capacity is limited.

Request the database review immediately if:

- The merge request doesn't need a backend review.
- The merge request skips the backend reviewer and goes straight to a backend maintainer.
- The merge request is time-sensitive, such as a security fix, an incident follow-up, or a release
  blocker.

If your backend reviewer is also a database reviewer, they can review both in one pass.

If the merge request adds a table, changes the schema, or introduces a new query pattern, you can
get early design feedback.
Ask a database reviewer or maintainer, or ask in `#database`.
This doesn't replace the database review.

If the suggested database reviewer is no longer available when you request the review, rerun the
`danger-review` job to get a new suggestion.

### Automated database review

The Database MR Reviewer is two GitLab Duo Agent Platform flows.
Each flow reviews one part of the database side of a merge request and posts one internal, advisory
note.
The note lists the problems a database maintainer would block the merge request for, and the missing
artifacts.

The flows do not replace the human database review.
The database reviewer and maintainer still review and approve the merge request.

| Flow | Reviews | Service account |
|------|---------|-----------------|
| [Database MR Reviewer: Queries](https://gitlab.com/explore/ai-catalog/flows/1021020) | Queries, query plans, bulk writes, locks, workers, feature flag rollout, and specs | `@ai-database-mr-reviewer-queries-gitlab-org` |
| [Database MR Reviewer: Migrations](https://gitlab.com/explore/ai-catalog/flows/1021019) | Migrations and schema changes | `@ai-database-mr-reviewer-migrations-gitlab-org` |

The definitions live in the
[`components/agents-and-flows/database-mr-reviewer`](https://gitlab.com/components/agents-and-flows/database-mr-reviewer)
project, in `flows/db-review-queries.yml` and `flows/db-review-migrations.yml`.

#### How a review starts

`@gitlab-bot` starts each flow through the GitLab Duo Agent Platform API after a merge request
pipeline finishes.
It starts the flows only on open, non-draft merge requests in `gitlab-org/gitlab` that have the
`~"database::review pending"` label.
It skips community contributions, and merge requests with a `~"db-review-flow-status::*"` label
from the previous flow.
It starts a flow when the merge request matches the rules of that flow:

| Flow | Changed files | Job that must succeed in the latest merge request pipeline |
|------|---------------|-------------------------------------------------------------|
| Queries | Ruby files outside specs under `app/`, `lib/`, `ee/app/`, or `ee/lib/` | `rspec:merge-auto-explain-logs` |
| Migrations | `db/migrate/`, `db/post_migrate/`, `ee/db/*/migrate/`, `ee/db/*/post_migrate/`, `lib/gitlab/background_migration/`, `db/docs/`, or `db/structure.sql` | `db:check-migrations` |

The migrations flow does not wait for `db:gitlabcom-database-testing`.
CI does not run `db:check-migrations` for a merge request that changes only
`lib/gitlab/background_migration/`, so that merge request gets only the queries flow.

Before it starts a flow, `@gitlab-bot` adds the `started` label of that flow, for example
`~"db-review-queries::started"`.
`@gitlab-bot` starts each flow once per merge request.
It skips a flow when the merge request has a status label of that flow.
When the flow submits its review, the service account of the flow becomes a reviewer of the merge
request.

To run a flow again, re-request a review from its service account.
To start a review yourself, request a review from the service account in the merge request sidebar,
or mention the service account in a comment.

#### What the flows check

Each flow keeps one internal note per merge request.
A later run replies in the thread of that note.
The reply lists the findings that are fixed, still open, new, or closed, and then the full review.
A reply from the author or a reviewer that explains a finding closes it.

Each run also sets the reviewer state of the flow: `requested_changes` when the review has a
blocking finding, and `reviewed` when it has none.

The queries flow runs these steps:

1. Adds the `~"db-review-queries::started"` label to the merge request.
1. Reads the merge request, its notes, the queries and plan links in the description, and the
   rollout issue of each feature flag.
1. Reads the `rspec:merge-auto-explain-logs` query log of the newest pipeline.
1. Maps the callers of each changed query: the query shape, the request or Sidekiq context, and the
   feature flag branch.
1. Reviews the queries, plans, bulk writes, locks, workers, flag rollout, and specs.
1. Checks each finding against the code, then posts the internal note or a reply in its thread.
1. Adds the `~"db-review-queries::completed"` label.
   A run that fails keeps the `started` label.

The migrations flow runs these steps:

1. Adds the `~"db-review-migrations::started"` label to the merge request.
1. Reads the merge request, the `db:gitlabcom-database-testing` results, the migration output in the
   description, and the release of each changed migration.
1. Reads the `db:check-migrations` and `db:check-schema` jobs of the newest pipeline.
1. Reviews migration timing, reversibility, indexes, foreign keys, new tables, partitioning, and
   edited migrations.
1. Checks each finding against the code, then posts the internal note or a reply in its thread.
1. Adds the `~"db-review-migrations::completed"` label.
   A run that fails keeps the `started` label.

The review prompts read the distilled database principles from the target branch of the merge
request, in the `.ai/principles/distilled/` directory: `database-fundamentals.md`,
`database-queries.md`, `database-schema.md`, `database-migrations.md`, `testing-migrations.md`,
and `workers.md`.

The review checklist of each flow is in the `.ai/database-review/` directory: `queries.md` and
`migrations.md`.
The flows do not read these files yet.
Each review prompt keeps its own copy of the checklist steps.

#### Limits

The flows cannot:

- Run Database Lab plans.
  The note lists the plans for a human reviewer to run, and marks index and rewrite suggestions as
  untested.
- Open `console.postgres.ai` links.
  The flows read only plan text that the author pasted into the description.
- Run specs.
  The queries flow uses only the new queries in the CI query log, and marks the callers that the
  specs do not cover.
- Search the merge request branch.
  Code search reads the default branch, so the queries flow adds the callers from the diff.

#### Rate a review

To rate a review, add one of these labels to the merge request:

- `~"db-review-flow::helpful"`
- `~"db-review-flow::unhelpful"`

The ratings guide the next changes to the flows.

#### Contribute to the flows

The flow definitions are YAML files reviewed in merge requests like any other code.

##### Change the review rules

The review rules are in two sets of files in `gitlab-org/gitlab`.

The review checklists in `.ai/database-review/` define the checks of each flow, including the
timing limits and the worst-case plans.
To change a checklist, open a merge request in `gitlab-org/gitlab` that edits `queries.md` or
`migrations.md`.
A database maintainer approves it.
The flows do not read these files yet, so make the same change in the review prompt of the flow.
For the steps, see [Change a flow](#change-a-flow).

The distilled principles in `.ai/principles/distilled/` hold the general database rules.
To change a principle, update the source documentation or the baseline file that the principle is
distilled from.
Edit a distilled file directly only as described in the [distilled principles review guide](ai_instruction_files_review.md#distilled-principles).
After the updated distilled file reaches the default branch, the next review run reads the new principle.
A principle change needs no flow release.

##### Change a flow

To change the steps, the tools, the output formats, or the prompts:

1. Clone the `components/agents-and-flows/database-mr-reviewer` project and edit
   `flows/db-review-queries.yml` or `flows/db-review-migrations.yml`.
   For the YAML syntax, see the [custom flow YAML schema](../user/duo_agent_platform/flows/custom_flows_schema.md).
1. Keep the file under the AI Catalog size limits: 40,960 bytes of YAML, and 81,920 bytes stored.
   The definitions are near these limits, and the CI of the project does not check them.
1. Test the change.
   Create a private flow in a test project with the edited YAML and enable it in the project.
   Then mention its service account on a merge request with database changes.
   For the steps, see [Create a flow](../user/duo_agent_platform/flows/custom.md#create-a-flow).
1. Open a merge request.
   A maintainer of the `components/agents-and-flows` group who is not the author approves it.
1. After the merge request merges, the maintainer pushes a tag.
   The tag runs the `catalog-sync` job, which publishes the new version and moves the pinned
   version of each consumer, including `gitlab-org/gitlab`.

##### Report a problem

To report a wrong or missing finding, open an issue in
[`components/agents-and-flows/database-mr-reviewer`](https://gitlab.com/components/agents-and-flows/database-mr-reviewer/-/issues)
and link the merge request and the note.

### How to prepare the merge request for a database review

To make reviewing easier and therefore faster, take
the following preparations into account.

#### Preparation when adding migrations

- Ensure `db/structure.sql` is updated as [documented](migration_style_guide.md#schema-changes), and additionally ensure that the relevant version files under
  `db/schema_migrations` were added or removed.
- Ensure that the Database Dictionary is updated as [documented](database/database_dictionary.md).
- Make migrations reversible by using the `change` method or include a `down` method when using `up`.
  - Include either a rollback procedure or describe how to rollback changes.
- Check that the [`db:check-migrations`](database/dbcheck-migrations-job.md) pipeline job has run successfully and the migration rollback behaves as expected.
  - Ensure the `db:check-schema` job has run successfully and no unexpected schema changes are introduced in a rollback. This job may only trigger a warning if the schema was changed.
  - Verify that the previously mentioned jobs continue to succeed whenever you modify the migrations during the review process.
- Add tests for the migration in `spec/migrations` if necessary. See [Testing Rails migrations at GitLab](testing_guide/testing_migrations_guide.md) for more details.
- [Lock retries](migration_style_guide.md#retry-mechanism-when-acquiring-database-locks) are enabled by default for all transactional migrations. For non-transactional migrations review the relevant [documentation](migration_style_guide.md#usage-with-non-transactional-migrations) for use cases and solutions.
- Ensure RuboCop checks are not disabled unless there's a valid reason to.
- When adding an index to a [large table](https://gitlab.com/gitlab-org/gitlab/-/blob/master/rubocop/rubocop-migrations.yml#L3),
  test its execution using `CREATE INDEX CONCURRENTLY` in [Database Lab](database/database_lab.md) and add the execution time to the MR description:
  - Execution time largely varies between Database Lab and GitLab.com, but an elevated execution time from Database Lab
    can give a hint that the execution on GitLab.com is also considerably high.
  - If the execution from Database Lab is longer than `10 minutes`, the [index](database/adding_database_indexes.md) should be moved to a [post-migration](database/post_deployment_migrations.md).
    Keep in mind that in this case you may need to split the migration and the application changes in separate releases to ensure the index
    is in place when the code that needs it is deployed.
- Manually trigger the [database testing](database/database_migration_pipeline.md) job (`db:gitlabcom-database-testing`) in the `test` stage.
  - This job runs migrations in a [Database Lab](database/database_lab.md) clone and posts to the MR its findings (queries, runtime, size change).
  - Review migration runtimes and any warnings.

#### Preparation when adding data migrations

Data migrations are inherently risky. Additional actions are required to reduce the possibility
of error that would result in corruption or loss of production data.

Include in the MR description:

- If the migration itself is not reversible, details of how data changes could be reverted in the event of an incident. For example, in the case of a migration that deletes records (an operation that most of the times is not automatically reversible), how could the deleted records be recovered.
- If the migration deletes data, apply the label `~data-deletion`.
- Concise descriptions of possible user experience impact of an error; for example, "Issues would unexpectedly go missing from Epics".
- Relevant data from the [query plans](#query-plans) that indicate the query works as expected; such as the approximate number of records that are modified or deleted.

#### Preparation when adding or modifying queries

##### Raw SQL

- Write the raw SQL in the MR description. Preferably formatted
  nicely with [pgFormatter](https://sqlformat.darold.net) or
  <https://paste.depesz.com> and using regular quotes
  (for example, `"projects"."id"`) and avoiding smart quotes (for example, <code>&#8220;projects&#8221;.&#8220;id&#8221;</code>). <!-- markdownlint-disable-line MD044 -->
  <!-- The line above uses HTML escape code to avoid triggering the NonStandardQuotes Vale rule. -->
- In case of queries generated dynamically by using parameters, there should be one raw SQL query for each variation.

  For example, a finder for issues that may take as a parameter an optional filter on projects,
  should include both the version of the query over issues and the one that joins issues
  and projects and applies the filter.

  There are finders or other methods that can generate a very large amount of permutations.
  There is no need to exhaustively add all the possible generated queries, just the one with
  all the parameters included and one for each type of queries generated.

  For example, if joins or a group by clause are optional, the versions without the group by clause
  and with less joins should be also included, while keeping the appropriate filters for the remaining tables.
- If a query is always used with a limit and an offset, those should always be
  included with the maximum allowed limit used and a non 0 offset.
- Include the queries that Rails runs for the change but that the diff doesn't show,
  such as validations and callbacks.
  For example, each `uniqueness` validation runs one `SELECT` for each record.
  With `case_sensitive: false`, the query compares `LOWER(column)`.
  An index on the `scope` columns and `column` leaves `LOWER(column)` as a filter.
  Index the `scope` columns and `LOWER(column)`, for example `(organization_id, LOWER(slug))`.

###### Tips for finding the SQL executed by the application

When reviewing queries, we want to assess the SQL query that is actually executed in the database,
including any scopes, pagination, and limits. It can be difficult or sometimes even impossible to
infer the exact query from reading the Rails code. To get the most accurate SQL, try using one
of these methods:

1. **Use the [performance bar](../administration/monitoring/performance/performance_bar.md)**:
   Manually test your feature, then click the `pg` section of the performance bar
   to see the SQL queries executed. To see the queries for an API request, find and select
   the request using the drop-down menu on the right-hand side.
1. **Check `development.log`**: Test your feature then look inside `log/development.log`
   in the GitLab directory to see all the queries executed by the application.
   This does not include queries executed in a Sidekiq worker.
1. **Run specs with `ActiveRecord::Base.logger`**: You can log queries to stdout by adding
   these blocks to your RSpec tests:

   ```ruby
   before do
     ActiveRecord::Base.logger = Logger.new($stdout)
   end

   after do
     ActiveRecord::Base.logger = nil
   end
   ```

   Run the tests with `bundle exec rspec <test_file>` and the queries will appear
   in the test output. This will only produce correct queries in integration tests.
   The output of unit tests may not be correct if there is an additional component modifying
   the ActiveRecord relation, such as pagination middleware.

##### Query Plans

- The query plan for each raw SQL query included in the merge request along with the link to the query plan following each raw SQL snippet.
- Provide a link to the plan generated using the `explain` command in the [postgres.ai](database/database_lab.md) chatbot. The `explain` command runs
  `EXPLAIN ANALYZE`.
  - If it's not possible to get an accurate picture in Database Lab, you may need to
    seed a development environment, and instead provide output
    from `EXPLAIN ANALYZE`. Create links to the plan using [explain.depesz.com](https://explain.depesz.com) or [explain.dalibo.com](https://explain.dalibo.com). Be sure to paste both the plan and the query used in the form.
- When providing query plans, make sure it hits enough data:
  - To produce a query plan with enough data, you can use the IDs of:
    - The `gitlab-org` namespace (`namespace_id = 9970`), for queries involving a group.
    - The `gitlab-org/gitlab-foss` (`project_id = 13083`) or the `gitlab-org/gitlab` (`project_id = 278964`) projects, for queries involving a project.
      - For queries involving membership of projects, `project_namespace_id` of these projects may be required to create a query plan. These are `15846663` (for `gitlab-org/gitlab`) and `15846626` (for `gitlab-org/gitlab-foss`)
    - The `gitlab-qa` user (`user_id = 1614863`), for queries involving a user.
      - Optionally, you can also use your own `user_id`, or the `user_id` of a user with a long history within the project or group being used to generate the query plan.
  - These IDs are a starting point, and they are not always the worst case.
    Also run a value with far fewer rows.
    If the plan checks the filtered column in `Filter` rather than `Index Cond`,
    also run a value that matches none.
    Include each plan whose shape differs from the first.
  - Use the largest input the code can send,
    such as the batch size or the number of IDs in an `IN` list.
  - For a filter on a date or a state, use the value that matches the most rows.
    For example, a query for snapshots that are not yet calculated
    matches the most rows at the start of a month.
  - Choose values that make the query read the most data,
    not values that are cheap because the tables hold no rows for them.
    A plan can still return 0 rows and be the worst case,
    such as a `LIMIT` query that reads most of an index without finding a match.
    If a query is used in batching, a proper example batch with adequate included results
    should be identified and provided.

    > [!note]
    > The `UPDATE` statement always returns 0 records. To identify the rows it updates, we need to check the following lines below.

    For example, the `UPDATE` statement returns 0 records, but we can see that it updates 1 row from the line starting with `-> Index scan`.:

    ```sql
    EXPLAIN UPDATE p_ci_pipelines SET updated_at = current_timestamp WHERE id = 1606117348;

     ModifyTable on public.p_ci_pipelines  (cost=0.58..3.60 rows=0 width=0) (actual time=5.977..5.978 rows=0 loops=1)
      Buffers: shared hit=339 read=4 dirtied=4
      WAL: records=20 fpi=4 bytes=21800
      I/O Timings: read=4.920 write=0.000
      ->  Index Scan using ci_pipelines_pkey on public.ci_pipelines p_ci_pipelines_1  (cost=0.58..3.60 rows=1 width=18) (actual time=0.041..0.044 rows=1 loops=1)
            Index Cond: (p_ci_pipelines_1.id = 1606117348)
            Buffers: shared hit=8
            I/O Timings: read=0.000 write=0.000
    ```

  - If your queries belong to a new feature in GitLab.com and thus they don't return data in production:
    - You may analyze the query and to provide the plan from a local environment.
    - [postgres.ai](https://postgres.ai/) allows updates to data (`exec UPDATE issues SET ...`) and creation of new tables and columns (`exec ALTER TABLE issues ADD COLUMN ...`).
  - If the query reads rows in a state that is rare today, seed that state in Database Lab
    and give the plan.
    For example, to test a retry job after an outage, set many rows to `failed`
    with `exec UPDATE`, and then run `exec ANALYZE <table>`.
    A query that is fast on the current data can time out on a backlog.
  - If the plan can change as the table grows, insert synthetic rows in Database Lab
    up to the expected size, and give the plan again.
  - More information on how to find the number of actual returned records in [Understanding EXPLAIN plans](database/understanding_explain_plans.md)
- For query changes, it is best to provide both the SQL queries along with the
  plan before and after the change. This helps spot differences quickly.
- Include data that shows the performance improvement, preferably in
  the form of a benchmark.
- When evaluating a query plan, we need the final query to be
  executed against the database. We don't need to analyze the intermediate
  queries returned as `ActiveRecord::Relation` from finders and scopes.
  PostgreSQL query plans are dependent on all the final parameters,
  including limits and other things that may be added before final execution.
  One way to be sure of the actual query executed is to check
  `log/development.log`.

#### Preparation when adding foreign keys to existing tables

- Include a migration to remove orphaned rows in the source table before adding the foreign key.
- Remove any instances of `dependent: ...` that may no longer be necessary.

#### Preparation when adding tables

- Order columns based on the [Ordering Table Columns](database/ordering_table_columns.md) guidelines.
- Add foreign keys to any columns pointing to data in other tables, including [an index](database/foreign_keys.md).
- Add indexes for fields that are used in statements such as `WHERE`, `ORDER BY`, `GROUP BY`, and `JOIN`s.
- New tables must be seeded by a file in `db/fixtures/development/`. These fixtures are also used
  to ensure that [upgrades complete successfully](database/dbmigrate_multi_version_upgrade_job.md),
  so it's important that new tables are always populated. The `run-dev-fixtures-ee` job fails when a
  table added by the merge request holds no rows after seeding.
  - Seed the row shapes that GitLab.com and GitLab Self-Managed instances hold,
    not only rows that pass validation.
    For example, add a row with `NULL` in a column that a loose foreign key with
    `async_nullify` sets to `NULL`.
    The upgrade job then tests later migrations, such as a `NOT NULL` constraint, against that row.
  - For a column that the application reads as code, such as a class name that it loads with
    `constantize`, seed a real value.
- Ensure that you do not use database tables to store
  [static data](cells/_index.md#static-data). Use a [fixed items model](fixed_items_model.md) instead.
- New tables and columns are not necessarily risky, but over time some access patterns are inherently
  difficult to scale. To identify these risky patterns in advance, we must document expectations for
  access and size. Include in the MR description answers to these questions:
  - What is the anticipated growth for the new table over the next 3 months, 6 months, 1 year? What assumptions are these based on?
  - How many reads and writes per hour would you expect this table to have in 3 months, 6 months, 1 year? Under what circumstances are rows updated? What assumptions are these based on?
  - Based on the anticipated data volume and access patterns, does the new table pose an availability risk to GitLab.com or GitLab Self-Managed instances? Does the proposed design scale to support the needs of GitLab.com and GitLab Self-Managed customers?

#### Preparation when removing columns, tables, indexes, or other structures

- Follow the [guidelines on dropping columns](database/avoiding_downtime_in_migrations.md#dropping-columns).
- Generally it's best practice (but not a hard rule) to remove indexes and foreign keys in a post-deployment migration.
  - Exceptions include removing indexes and foreign keys for small tables.
- When dropping indexes, verify that composite indexes can serve as replacements by checking [composite index column order requirements](database/adding_database_indexes.md#composite-index-column-order).
- If you're adding a composite index, another index might become redundant, so remove that in the same migration.
  For example adding `index(column_A, column_B, column_C)` makes the indexes `index(column_A, column_B)` and `index(column_A)` redundant.

#### Preparation when using bulk update operations

Using `update`, `upsert`, `delete`, `update_all`, `upsert_all`, `delete_all`, or `destroy_all`
ActiveRecord methods requires extra care because they modify data and can perform poorly, or they
can destroy data if improperly scoped. These methods are also
[incompatible with Common Table Expression (CTE) statements](sql.md#when-to-use-common-table-expressions).
Danger will comment on a merge request diff when these methods are used.

Follow documentation for [preparation when adding or modifying queries](#preparation-when-adding-or-modifying-queries)
to add the raw SQL query and query plan to the merge request description, and request a database review.

### Useful tips

- If you often find yourself applying and reverting migrations from a specific branch, you might want to try out
  [`scripts/database/migrate.rb`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/scripts/database/migrate.rb)
  to make this process more efficient.

### How to review for database

#### Basic Migration Requirements

- Make sure the [database testing](database/database_migration_pipeline.md) job (`db:gitlabcom-database-testing`) is passing.
- Verify that `db/structure.sql` contains only changes related to migrations in this merge request - no unrelated schema modifications
- Check migrations are [reversible](migration_style_guide.md#reversibility) and implement a `#down` method
- Ensure migrations are either run within a transaction (Rails default) or use only concurrent operations with [disable_ddl_transaction!](migration_style_guide.md#disable-transaction-wrapped-migration)
- Check that the relevant version files under `db/schema_migrations` were added or removed

#### Style and Standards Compliance

- Make sure migrations follow [database migration style guide](migration_style_guide.md)
  - [Check ordering of columns](database/ordering_table_columns.md)
  - [Check indexes are present for foreign keys](database/foreign_keys.md)

#### Large Table and Size Restrictions

- Verify that indexes and columns are not added to pre-existing tables [over the size threshold](database/large_tables_limitations.md). The author can choose to file an [exception request](https://gitlab.com/gitlab-org/database-team/team-tasks/-/issues/new?description_template=schema_change_exception) with the database frameworks team if needed
- If an index to a large table is added and its execution time was elevated (more than 1h) on [Database Lab](database/database_lab.md):
  - Make sure to follow the steps to add it [asynchronously](database/adding_database_indexes.md#create-indexes-asynchronously)
  - Maintainer: After the merge request is merged, notify Release Managers about it on `#f_upcoming_release` Slack channel

#### Timing and Performance Standards

- Check [timing guidelines for migrations](migration_style_guide.md#how-long-a-migration-should-take)
- Check queries timing (if any): In a single transaction, cumulative query time executed in a migration needs to fit comfortably in 15 seconds - preferably much less than that - on GitLab.com
- General guideline is for queries to come in below [100ms execution time](database/query_performance.md#timing-guidelines-for-queries)

### Migration Placement and Timing

- Establish a time estimate for execution on GitLab.com
- Choose the appropriate [migration type](migration_style_guide.md#choose-an-appropriate-migration-type)
- Data migrations should be reversible or should come with a comment on why it's no-oped or non-reversible. This applies to all types of migrations (regular, post-deploy, background migrations)

#### Background Migration Specifics

- Check [batched background migrations](database/batched_background_migrations.md)
- Take note of the time estimates provided from the `gitlab-com-database-testing` comment (titled **Database Migrations (on the main database)** etc.) to make sure they adhere to our [query performance guidelines](database/query_performance.md#timing-guidelines-for-queries)
- Background migrations are usually used, but not limited to:
  - Migrating data in larger tables
  - Making numerous SQL queries per record in a dataset
- Review queries (for example, make sure batch sizes are fine)
- Follow the placement guidelines above in the section [Migration Placement and Timing](#migration-placement-and-timing)

### New Table and Column Reviews

- Review relational modeling and design choices
  - Consider [access patterns and data layout](database/layout_and_access_patterns.md) if new tables or columns are added
  - Check [Datastore guidance](database/datastore_guidance.md) is followed
- Are the stated access patterns and volume reasonable? Do the assumptions they're based on seem sound? Do these patterns pose risks to stability?
- Are the columns [ordered to conserve space](database/ordering_table_columns.md)?
- Are there foreign keys for references to other tables?
- For column removals, make sure the column has been [ignored in a previous release](database/avoiding_downtime_in_migrations.md#dropping-columns)

### Query Performance Analysis

- Check for any overly complex queries and queries the author specifically points out for review (if any)
- Verify all new and modified queries include both SQL statements and query plans from [Database Lab](database/database_lab.md) in the merge request description
- For given queries, review parameters regarding data distribution
- [Check query plans](database/understanding_explain_plans.md) and suggest necessary improvements to queries (eg: restructuring the query, adding/removing indexes, etc). If there are open questions reach out to the #database_maintainers channel.
- Avoid N+1 problems and minimize the [query count](merge_request_concepts/performance.md#query-counts)

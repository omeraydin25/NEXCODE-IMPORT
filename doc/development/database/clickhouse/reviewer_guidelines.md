---
stage: none
group: unassigned
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: ClickHouse reviewer guidelines
---

This page provides introductory material and guidance for ClickHouse reviewers.

## Scope of a ClickHouse Reviewer's Work

ClickHouse reviewers are domain experts with experience in the ClickHouse OLAP database.
A ClickHouse database review is required whenever application code that interacts with ClickHouse is modified. Examples include:

- Adding a new ClickHouse migration.
- Changing a service class that executes ClickHouse queries.
- Introducing a new ClickHouse query.

The reviewer's responsibility is to verify ClickHouse-specific changes and ensure they work correctly in all GitLab environments where ClickHouse might be configured.

## Resources for ClickHouse Reviewers

- [ClickHouse within GitLab](clickhouse_within_gitlab.md): overview of ClickHouse usage in GitLab.
- [GitLab Database Reviewer Guidelines](../database_reviewer_guidelines.md): general principles that also apply to ClickHouse, especially regarding database migrations.
  ClickHouse follows the same **pre-deployment** and **post-deployment** migration strategy as our relational databases.

## General Guidelines

### Ensuring Database Schema Consistency

The ClickHouse schema is stored in [`main.sql`](https://gitlab.com/gitlab-org/gitlab/-/blob/master/db/click_house/main.sql?ref_type=heads).
Migrations update this file.

The `clickhouse:check-schema` CI job fails the pipeline when `main.sql` does not match the schema built from migrations. If it fails:

- Check the job logs.
- For false positives, such as ClickHouse version mismatches, add the `pipeline:skip-check-clickhouse-schema` label and open a follow-up issue to discuss the differences.
- To fix valid differences, run:

  ```shell
  bundle exec rake gitlab:clickhouse:migrate; bundle exec rake gitlab:clickhouse:schema:dump
  ```

The [`clickhouse:migrate:multi-version-upgrade`](multi_version_upgrade_job.md) job runs migrations on tables with data.
Check its logs for migrations that swap a table, rebuild a projection, or drop a column.
The job is allowed to fail, so check its logs even when the pipeline passes.

### Schema changes in post-deployment migrations

Application code builds some queries from the committed schema cache (`db/click_house/schema_cache/`),
not from the live database.
Post-deployment migrations run after the new code is deployed.

Verify that schema changes the code depends on, such as new tables or columns, are in regular migrations.
Use post-deployment migrations for changes that the code doesn't depend on, such as dropping unused columns or adding non-critical projections.
See [choose an appropriate migration type](../../migration_style_guide.md#choose-an-appropriate-migration-type).

### Order of `ALTER` statements in migrations

Verify that each migration follows the rules in
[Order `ALTER` statements around background mutations](clickhouse_within_gitlab.md#order-alter-statements-around-background-mutations):

- Statements that start a background mutation, such as `MATERIALIZE PROJECTION`,
  `DROP PROJECTION`, or `DROP INDEX`, are the last statements in `up` or `down` where possible.
- When any statement runs after a background mutation, every `ALTER` in the same `up` or `down`
  method, and in the helper methods it calls, uses `execute_when_idle`.
- Every `ALTER` on a table that an earlier migration left with a background mutation uses
  `execute_when_idle`.
  This includes later migrations in the same merge request.
- Every `ADD` and `DROP` statement uses `IF EXISTS` or `IF NOT EXISTS`, because a failed migration
  reruns from the start.
- A passing pipeline does not prove the order is safe.
  CI/CD runs a single ClickHouse server, not ClickHouse Cloud, so read the statement order yourself.
- The `Migration/ClickHouseAlterDuringMutation` RuboCop cop checks the order in each migration.
  Check these cases yourself, because the cop does not detect them:
  - A mutation from an earlier migration
  - A `MODIFY COLUMN` that changes a column type, a `DROP COLUMN`, or a lightweight `DELETE FROM`
  - SQL that is not passed to `execute` as a string literal, such as SQL in a constant or a local
    variable, or SQL sent with `connection.execute`
- The cop treats `if` and `else` branches as if they run one after the other, so it can flag a
  migration where only one branch runs.

## Database Query Review

ClickHouse queries in GitLab can be written in two ways:

1. **Raw SQL queries**
1. **QueryBuilder** - an ActiveRecord-like abstraction ([documentation](clickhouse_within_gitlab.md#writing-query-conditions))

When reviewing raw SQL queries, pay close attention to variable interpolation:

- Prefer: Variables must use the ClickHouse placeholder syntax to prevent sensitive data from being logged:

  ```ruby
  sql = 'SELECT * FROM events WHERE id > {min_id:UInt64}'
  ```

- Fixed string interpolation (e.g., when the string is assigned to a Ruby constant) should always use proper quoting to prevent SQL injection or malformed queries:

  ```ruby
  SQL = "SELECT * FROM events WHERE type = #{ClickHouse::Client::Quoting.quote('Issue')}"
  ```

## Database Query Performance Review

While ClickHouse can handle large datasets efficiently, we aim to keep query execution under 10 seconds even for complex aggregations.
Performance expectations vary based on feature usage and dataset size.

When reviewing a query:

1. Ask the author to provide the raw SQL if it's not clearly visible in the code.
1. Review the table structure (`SHOW CREATE TABLE table_name FORMAT raw`) to understand partitioning and primary keys.
1. Confirm that query filters align with the table's primary key or partitioning columns.

**Example Query:**

```sql
SELECT count(DISTINCT contributions.author_id) AS contributor_count
FROM (
  SELECT argMax(author_id, contributions.updated_at) AS author_id
  FROM contributions
  WHERE
    startsWith(contributions.path, {namespace_path:String})
    AND contributions.created_at BETWEEN {from:Date} AND {to:Date}
  GROUP BY id
) contributions
```

This query performs well if its filter columns (`path`, `created_at`) are included in the primary key:

```sql
CREATE TABLE contributions (
  id UInt64,
  path String,
  author_id UInt64,
  target_type LowCardinality(String),
  action UInt8,
  created_at Date,
  updated_at DateTime64(6, 'UTC')
) ENGINE = ReplacingMergeTree
PARTITION BY toYear(created_at)
ORDER BY (path, created_at, author_id, id);
```

**Performance validation steps:**

- Test with representative parameters (for example, `namespace_path='9970/'`, date range for one month).
- Run the query and note elapsed time and rows read:

  ```plaintext
  Elapsed: 0.062s
  Read: 1,111,111 rows (15.55 MB)
  ```

- Compare scanned rows to total table rows (`SELECT COUNT(*) FROM contributions`). A well-constrained query should read only a fraction of total rows.

**Inspecting the query plan:**

Use `EXPLAIN indexes=1` to verify that filters use primary key indexes:

```sql
EXPLAIN indexes=1
SELECT count(DISTINCT author_id) FROM contributions ...
FORMAT raw
```

Excerpt from the plan:

```plaintext
PrimaryKey
  Keys:
    path
    created_at
  Condition: and((created_at in (-Inf, 20361]), and((created_at in [20332, +Inf)), (path in ['9970/', '99700'))))
  Parts: 11/11
  Granules: 185/72937
  Search Algorithm: generic exclusion search
```

In the output, look for the `PrimaryKey` section and check the **Granules** ratio.
For example: `185/72937` granules mean only a small subset of the table was scanned - ideal for performance.

**When to raise a discussion about performance:**

- The query scans more than 10 million rows.
- The query consistently exceeds 5-10 seconds execution time.
- The query will be frequently executed.

Ensure performance validation uses real-world (or synthetic) data from large namespaces (for example, `gitlab-org` or `gitlab-org/gitlab`).

## New materialized views review

Make sure the materialized view is created with the `POPULATE` keyword or has a backfill migration for large datasets.

## Table Engine Specific Behavior

With the **MergeTree** family, the *primary key* (that is, `ORDER BY`) defines the sort/index, not a uniqueness constraint. Rows with the same primary-key values can coexist. If your ingestion pipeline might produce duplicates or updates, you must handle them at read time (or pick an engine that collapses versions).

### `MergeTree` engine

- No automatic deduplication.
- Use when data is strictly append-only and duplicates cannot occur (for example, immutable event logs).

```sql
CREATE TABLE events
(
  event_id  UInt64,
  timestamp DateTime,
  user_id   UInt64,
  payload   String
)
ENGINE = MergeTree
PARTITION BY toYYYYMM(timestamp)
ORDER BY (event_id, timestamp);
```

### `ReplacingMergeTree`

`ReplacingMergeTree` can collapse duplicate primary keys during background merges (non-deterministic timing). Reads can still see multiple versions until merges occur, so query-time deduplication is recommended.

Best practice:

- Provide a version column (monotonic, typically a `DateTime64`).
- Optional deleted flag (`Bool` type) for soft deletes.

> [!note]
> If you omit the version parameter, the deduplicated row after a merge is arbitrary.

```sql
CREATE TABLE items
(
  id         UInt64,
  name       String,
  status     LowCardinality(String),
  updated_at DateTime64(6), -- acts as the version
  deleted    Bool DEFAULT 0 -- deleted flag for marking a record deleted
)
ENGINE = ReplacingMergeTree(updated_at, deleted)
ORDER BY id
```

To deduplicate the rows, use `argMax` by the version column and `GROUP BY` the primary key:

```sql
SELECT *
FROM (
  SELECT
    id,
    argMax(name,       updated_at) AS name,
    argMax(status,     updated_at) AS status,
    argMax(deleted,    updated_at) AS deleted
  FROM items
  GROUP BY id
) AS items
WHERE deleted = false
```

In the ClickHouse console or in the test cases you may use the `FINAL` modifier.

```sql
SELECT * FROM items FINAL;
```

> [!note]
> Avoid FINAL in production queries. FINAL forces on-the-fly collapsing/merging and can be very expensive I/O-wise. Prefer the query-time dedup pattern mentioned above.

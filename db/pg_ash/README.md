# pg_ash (vendored)

This directory holds a verbatim copy of the pg_ash install script. pg_ash is
Active Session History for PostgreSQL: it samples `pg_stat_activity` and rolls
the samples up so you can see what the database was busy with in the past.

## Provenance

- **Upstream:** <https://github.com/NikolayS/pg_ash>
- **Pinned tag:** `v2.0-rc3`, commit `411e4929a24cd28e26bef5b5f0a260c798357974` (2026-11-30)
- **Version:** 2.0-rc3
- **License:** Apache-2.0 (see `LICENSE`)

`ash-install.sql` is a verbatim copy of upstream `sql/ash-install.sql`. Do not
edit it here.

To refresh to a new upstream release, run the vendoring script with its tag:

```shell
scripts/vendor-pg-ash v2.0-rc3
```

The script clones upstream (or reads `--upstream PATH`), resolves the tag to a
commit, and checks before it writes anything:

- `sql/ash-install.sql` matches the SHA-256 that the release notes publish.
- The tag matches the version the script stamps into `ash.config`.
- `Gitlab::Database::PgAsh::PsqlScript` can turn every line of the script that
  starts with a backslash into SQL. If it cannot, teach it the new line in its
  own change.
- The files it writes have no uncommitted changes.

It then copies `sql/ash-install.sql` and `LICENSE` from that commit, updates the
Provenance list above and `Gitlab::Database::PgAsh::VENDORED_VERSION`, and
leaves the result uncommitted. After you commit it, running the script again for
the same tag changes nothing. For a release whose notes publish no SHA-256,
compare the checksum by hand and pass `--without-published-checksum`.

Then check the release by hand:

1. Run `gitlab:db:pg_ash:uninstall` and `gitlab:db:pg_ash:install` locally.
   Call the three `admin/database_diagnostics/active_session_history*.json`
   endpoints (the queries endpoint requires `?wait_event_type=IO`), then run
   `gitlab:db:pg_ash:report`. Their specs stub `pg_ash`, so a reader that changed
   its arguments or columns only fails against a real install.
1. Check the license. Automated license checks do not cover files copied into
   the tree by hand. See [the licensing guide](../../doc/development/licensing.md).

## How it is installed

An administrator installs pg_ash on purpose. No migration applies it, and
nothing applies it at boot:

```shell
bundle exec rake gitlab:db:pg_ash:install
bundle exec rake gitlab:db:pg_ash:status
bundle exec rake gitlab:db:pg_ash:uninstall   # drops the schema and all data
```

The script is pure SQL and PL/pgSQL. It needs no C extension, no
`shared_preload_libraries` entry, and no server restart.

## Re-running install, and why it is not an upgrade

Running `install` again with the same vendored version is a no-op. Tables use
`create ... if not exists`; functions are replaced (existing EXECUTE grants
are snapshotted and re-applied), leaving the collected samples, the `ash.config`
settings and `installed_at` untouched. It runs inside a single
transaction, so a failure part-way rolls back and re-running after one is safe.

## How sampling is driven

Installing does not start sampling. `Gitlab::Metrics::Samplers::PgAshSampler` runs
a thread in every Sidekiq process, and the process that wins a Redis exclusive
lease calls `ash.take_sample()` on a fixed cadence. One process samples at a
time.

Two application settings control it, both in the `database_settings` JSONB
column and editable under **Admin** > **Settings** > **Metrics and profiling**:
`pg_ash_sampling_enabled` (off by default) and
`pg_ash_sample_interval_seconds` (1 by default, 1 to 60). The sampler re-reads
both on every tick, so a change needs no restart, but each process picks it up
within its application settings cache window.

The sampler writes the interval back into `ash.config`, because pg_ash uses its
own copy for missed-sample bookkeeping. When the interval in `ash.config` is
different, it first truncates `ash.sample`, `ash.rollup_1m` and `ash.rollup_1h`
and clears the rollup watermarks in the same transaction, because pg_ash weighs
every sample by the current interval.

Upstream schedules rollup and retention (`ash.rollup_minute`,
`ash.rollup_hour`, `ash.rotate`, `ash.rollup_cleanup`) with pg_cron. GitLab
has no pg_cron, so `Database::PgAshMaintenanceWorker` runs them from
`config/schedule.yml` at the upstream cadence, under the same gate as the
sampler. `ash.rotate` rolls up the slot it is about to truncate, then fails
if a minute inside `rollup_1m_retention_days` is still missing from
`ash.rollup_1m`. The minute job keeps that catch-up small.

## Why the schema is invisible to the schema tooling

pg_ash puts its objects in a Postgres schema named `ash`, which is not part of
`Gitlab::Database::EXTRA_SCHEMAS` and has no `db/docs` entries. Two consequences:

- Statements against `ash` have to run with the query analyzers suppressed.
  `Gitlab::Database::PgAsh::Installer` does this.
- `ash` is outside the Rails search path, so the dictionary specs never see its
  tables. Only `spec/db/schema_spec.rb`, which counts schemas, would notice, and
  it does not, because CI never installs pg_ash.

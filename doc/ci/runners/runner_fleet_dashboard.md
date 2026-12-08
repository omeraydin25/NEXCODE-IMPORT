---
stage: Verify
group: CI Platform
info: To determine the technical writer assigned to the Stage/Group associated with this page, see <https://handbook.gitlab.com/handbook/marketing/product-and-technical-marketing/technical-writing/#assignments>
title: Runner fleet dashboard for administrators
---

{{< details >}}

- Tier: Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

As a GitLab administrator, you can use the runner fleet dashboard to assess the health of your instance runners.
The runner fleet dashboard shows:

- Recent CI errors caused by runner infrastructure
- Number of concurrent jobs executed on most busy runners
- Compute minutes used by instance runners
- Job queue times

![Runner fleet dashboard displaying status, usage, and performance metrics.](img/runner_fleet_dashboard_v17_1.png)

## Dashboard metrics

{{< details >}}

Status: Beta

{{< /details >}}

{{< history >}}

- **Runner usage** and **Wait time to pick up job** metrics [changed](https://gitlab.com/gitlab-org/gitlab/-/issues/424789) to [beta](../../policy/development_stages_support.md#beta) in GitLab 17.1.
- Date range for **Runner usage** [introduced](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/182095) in GitLab 17.10.

{{< /history >}}

The following metrics are available in the runner fleet dashboard:

> [!note]
> To view the {{< ui text="Runners|Runner Usage" >}} metric and the wait time history chart, you must configure the [ClickHouse integration](../../integration/clickhouse.md).
>
> <i class="fa-youtube-play" aria-hidden="true"></i>
> For an overview, see [setting up runner fleet dashboard with ClickHouse](https://www.youtube.com/watch?v=YpGV95Ctbpk).
> <!-- Video published on 2023-12-19 -->

| Metric                  | Description |
|-------------------------|-------------|
| Online                  | Number of runners that are online for the entire instance. |
| Offline                 | Number of runners that are offline. Runners that were registered but never connected to GitLab are not included in this count. |
| Most active runners     | Up to five instance runners with the most running jobs, and the number of jobs each one is running. Runners with no running jobs are not shown. |
| Runner usage            | Requires ClickHouse. The compute minutes used in the selected date range by the five projects and the five instance runners that used the most. The rest are combined into {{< ui text="Runners\|Other projects" >}} and {{< ui text="Runners\|Other runners" >}}. The default range is the previous month, and a range can cover up to 365 days. You can export the compute minutes for each project as a CSV file for cost analysis. |
| Most recent failures    | Up to two of the most recent jobs on instance runners that failed because of a runner system failure. Appears instead of {{< ui text="Runners\|Runner Usage" >}} when ClickHouse is not configured. |
| Wait time to pick a job | The median, 75th, 90th, and 99th percentile times that the 100 most recent jobs waited in the queue before an instance runner picked them up. With ClickHouse, a chart also shows the wait time history for the past three hours. This metric provides insights into whether your runners are capable of servicing the CI/CD job queue in your organization's target service-level objectives (SLOs). |

## View the runner fleet dashboard

Prerequisites:

- You must be an administrator.
- To view the {{< ui text="Runners|Runner Usage" >}} metric and the wait time history chart, you must configure the [ClickHouse integration](../../integration/clickhouse.md).

To view the runner fleet dashboard:

1. In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
1. In the left sidebar, select {{< ui text="Admin|CI/CD" >}} > {{< ui text="Runners" >}}.
1. Select {{< ui text="Runners|Fleet dashboard" >}}.

## Export compute minutes used by instance runners

Prerequisites:

- You must have administrator access to the instance.
- You must configure the [ClickHouse integration](../../integration/clickhouse.md).

To analyze runner usage, you can export a CSV file that contains the number of jobs and executed runner minutes. The
CSV file shows the runner type and job status for each project. The CSV is sent to your email when the export is completed.

To export compute minutes used by instance runners:

1. In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
1. In the left sidebar, select {{< ui text="Admin|CI/CD" >}} > {{< ui text="Runners" >}}.
1. Select {{< ui text="Runners|Fleet dashboard" >}}.
1. Select {{< ui text="Runners|Export as CSV" >}}.

# frozen_string_literal: true

class ProductivityAnalytics
  include Gitlab::Utils::StrongMemoize

  attr_reader :merge_requests, :sort

  METRIC_COLUMNS = {
    'days_to_merge' => "DATE_PART('day', merge_request_metrics.merged_at - merge_requests.created_at)",
    'time_to_first_comment' => "DATE_PART('day', merge_request_metrics.first_comment_at - merge_requests.created_at)*24+DATE_PART('hour', merge_request_metrics.first_comment_at - merge_requests.created_at)",
    'time_to_last_commit' => "DATE_PART('day', merge_request_metrics.last_commit_at - merge_request_metrics.first_comment_at)*24+DATE_PART('hour', merge_request_metrics.last_commit_at - merge_request_metrics.first_comment_at)",
    'time_to_merge' => "DATE_PART('day', merge_request_metrics.merged_at - merge_request_metrics.last_commit_at)*24+DATE_PART('hour', merge_request_metrics.merged_at - merge_request_metrics.last_commit_at)",
    'commits_count' => 'commits_count',
    'loc_per_commit' => '(diff_size/commits_count)',
    'files_touched' => 'modified_paths_size'
  }.freeze

  METRIC_TYPES = METRIC_COLUMNS.keys.freeze
  DEFAULT_TYPE = 'days_to_merge'
  SCATTERPLOT_LIMIT = 10_000

  def self.start_date
    ApplicationSetting.current&.productivity_analytics_start_date
  end

  def initialize(merge_requests:, sort: nil)
    @merge_requests = merge_requests.joins(:metrics)
    @sort = sort
  end

  def histogram_data(type:)
    return unless column = METRIC_COLUMNS[type]

    histogram_query(column).to_h do |data|
      [data[:metric]&.to_i, data[:mr_count]]
    end
  end

  def scatterplot_data(type:)
    return unless column = METRIC_COLUMNS[type]

    scatterplot_rows(column).first(SCATTERPLOT_LIMIT).to_h do |data|
      [data.id, { metric: data[:metric], merged_at: data[:merged_at] }]
    end
  end

  def scatterplot_truncated?(type:)
    return false unless column = METRIC_COLUMNS[type]

    scatterplot_rows(column).size > SCATTERPLOT_LIMIT
  end

  def merge_requests_extended
    columns = METRIC_COLUMNS.map do |type, column|
      Arel::Nodes::As.new(Arel.sql(column), Arel.sql(type)).to_sql
    end
    columns.unshift(MergeRequest.arel_table[Arel.star])

    MergeRequest.joins(:metrics).select(columns).id_in(merge_requests).order(sorting)
  end

  private

  def chart_relation
    # The finder relation already joins merge_requests and merge_request_metrics, so we select from it directly.
    # Filters and sorts such as approved_by_usernames or popularity group it, so those keep the subquery.
    return merge_requests.reorder(nil) if merge_requests.group_values.empty?

    MergeRequest::Metrics.joins(:merge_request).where(merge_request_id: merge_requests)
  end

  def histogram_query(column)
    chart_relation
      .select("#{column} as metric, count(*) as mr_count")
      .group(column)
  end

  def scatterplot_rows(column)
    strong_memoize_with(:scatterplot_rows, column) do
      # One extra row tells us whether the limit cut off any results.
      scatterplot_query(column).limit(SCATTERPLOT_LIMIT + 1).to_a
    end
  end

  def scatterplot_query(column)
    chart_relation
      .select("#{column} as metric, merge_requests.id, merge_request_metrics.merged_at")
      .order("merge_request_metrics.merged_at DESC, merge_requests.id DESC")
  end

  def sorting
    return default_sorting unless sort

    column, direction = sort.split(/_(asc|desc)$/i)

    return default_sorting unless column.in?(METRIC_TYPES)

    Arel.sql("#{column} #{direction}")
  end

  def default_sorting
    { id: :desc }
  end
end

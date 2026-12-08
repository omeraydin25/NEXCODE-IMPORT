# frozen_string_literal: true

# Reports a memory metric measured over several runs for the memory CI jobs: the median
# as an OpenMetrics gauge, and a summary comparing it with the default branch.
#
# If the result is more than the warning threshold above the default branch, #exit_code
# returns WARN_EXIT_CODE so the job can be allowed to fail as a warning.
class MemoryMetricReport
  WARN_EXIT_CODE = 202
  DOCS_URL = 'https://docs.gitlab.com/development/performance/#derailed-benchmarks'

  attr_reader :metric_name
  attr_accessor :baseline

  def self.median(values)
    sorted = values.sort
    ((sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0).round(1)
  end

  # @param increase_message [String] explains a notable increase, as a format string that can use
  #   %<change>s (always positive) and %<default_branch>s
  # @param decrease_message [String] explains a notable decrease, in the same way
  def initialize(
    metric_name:, title:, runs:, warn_threshold_mb:, increase_message:, decrease_message:,
    extra_rows: [], default_branch: ENV.fetch('CI_DEFAULT_BRANCH', 'master'))
    raise ArgumentError, 'runs must not be empty' if runs.empty?

    @metric_name = metric_name
    @title = title
    @runs = runs
    @warn_threshold_mb = warn_threshold_mb
    @increase_message = increase_message
    @decrease_message = decrease_message
    @extra_rows = extra_rows
    @default_branch = default_branch
    @median = self.class.median(runs)
  end

  def metrics
    <<~METRICS
      # TYPE #{metric_name} gauge
      # UNIT #{metric_name} mebibytes
      #{metric_name} #{median}
    METRICS
  end

  # @return [Float, nil] the change from the default branch in MiB, or nil without a baseline
  def change
    baseline && (median - baseline).round(1)
  end

  def warn?
    !change.nil? && change > warn_threshold_mb
  end

  def exit_code
    warn? ? WARN_EXIT_CODE : 0
  end

  def summary
    rows = [['This pipeline', "#{median} MiB (runs: #{runs.map { |r| r.round(1) }.join(', ')})"], *extra_rows]

    if change
      rows << [default_branch, "#{baseline} MiB"]
      rows << ['Change', "#{format('%+.1f', change)} MiB (notable above +/-#{warn_threshold_mb} MiB)"]
    end

    width = rows.map { |label, _| label.length }.max + 1
    lines = rows.map { |label, value| "  #{"#{label}:".ljust(width)} #{value}\n" }

    "#{title} (#{metric_name})\n\n#{lines.join}\n#{verdict}"
  end

  private

  attr_reader :runs, :median, :title, :warn_threshold_mb, :increase_message, :decrease_message,
    :extra_rows, :default_branch

  def verdict
    if change.nil? && ENV['CI_COMMIT_REF_NAME'] == default_branch
      "Running on #{default_branch}, so there's nothing to compare with.\n"
    elsif change.nil?
      "No #{default_branch} result to compare with.\n"
    elsif warn?
      "WARNING: #{explain(increase_message)}\nFor more information, see #{DOCS_URL}.\n"
    elsif change < -warn_threshold_mb
      "#{explain(decrease_message)}\n"
    else
      "No notable change from #{default_branch}.\n"
    end
  end

  def explain(message)
    format(message, change: change.abs, default_branch: default_branch).chomp
  end
end

# frozen_string_literal: true

# Fails a request spec when a REST API list runs a database query once per row,
# unless the endpoint and table are on the allow list.
# https://gitlab.com/gitlab-org/gitlab/-/work_items/636330
module RestListRepeatedQueries
  MIN_ROWS = 2
  REPORT_DIR = 'rspec/rest_list_repeated_queries'
  ALLOWLIST_PATH = 'spec/support/rest_list_repeated_queries_allowlist.yml'
  IGNORED_SQL = /\A\s*(?:SAVEPOINT|RELEASE|ROLLBACK|BEGIN|COMMIT)\b/i
  TABLE = /\bFROM\s+"?(\w+)"?/i
  WRITTEN_TABLE = /\b(?:INTO|UPDATE)\s+"?(\w+)"?/i
  SPEC_PATHS = %r{\A\./(?:(?:ee/)?spec/requests/|spec/support_specs/rest_list_repeated_queries_spec\.rb\z)}

  Finding = Struct.new(:location, :endpoint, :path, :table, :rows, :runs, :sql, keyword_init: true)

  class << self
    attr_accessor :current_example

    def findings
      @findings ||= []
    end

    def mode
      ENV.fetch('REST_LIST_REPEATED_QUERIES', 'report')
    end

    def watching?(path)
      mode != 'off' && path.to_s.start_with?('/api/') &&
        current_example&.metadata&.fetch(:rerun_file_path, nil).to_s.match?(SPEC_PATHS)
    end

    def allowlist
      @allowlist ||= YAML.safe_load_file(Rails.root.join(ALLOWLIST_PATH)) || {}
    end

    # @note A query counts as per-row when the same query, with different values,
    #   runs at least once for each row in the list.
    def check(request, response, queries)
      rows = list_size(response)
      return unless rows && rows >= MIN_ROWS

      endpoint = endpoint_of(request)
      new_findings = queries.group_by { |sql| fingerprint(sql) }.filter_map do |shape, same_shape|
        distinct = same_shape.map { |sql| strip_comment(sql) }.uniq.size
        next if distinct < rows

        finding = Finding.new(
          location: current_example&.id,
          endpoint: endpoint,
          path: request.path,
          table: table_of(same_shape.first, shape),
          rows: rows,
          runs: distinct,
          sql: normalize(same_shape.first)
        )
        report(finding)
        finding unless allowed?(finding)
      end

      fail_with(new_findings) if new_findings.any? && mode == 'fail'
    end

    private

    def list_size(response)
      return unless response.status == 200 && response.headers['X-Per-Page']
      return unless response.media_type == 'application/json' && response.body.start_with?('[')

      Gitlab::Json::SafeParser.parse(response.body).size
    end

    def endpoint_of(request)
      route = request.env['api.endpoint']&.route
      route ? "#{route.request_method} #{route.origin}" : "#{request.request_method} #{request.path}"
    end

    def allowed?(finding)
      Array(allowlist[finding.endpoint]).include?(finding.table)
    end

    def fail_with(new_findings)
      details = new_findings.map { |f| "- #{f.table} (#{f.runs} runs for #{f.rows} rows): #{f.sql}" }
      RSpec::Expectations.fail_with(<<~MSG)
        #{new_findings.first.endpoint} runs a query once per row:
        #{details.join("\n")}

        Preload the association, or batch the lookup. If the query must stay, add the table
        under this endpoint in #{ALLOWLIST_PATH}.
        See https://docs.gitlab.com/development/api_styleguide/#verifying-with-tests
      MSG
    end

    def report(finding)
      findings << finding

      FileUtils.mkdir_p(REPORT_DIR)
      file = File.join(REPORT_DIR, "#{ENV.fetch('CI_JOB_NAME_SLUG', 'rspec')}.#{Process.pid}.ndjson")
      File.open(file, 'a') { |f| f.puts(Gitlab::Json.dump(finding.to_h)) }
    end

    # @note Falls back to the query's fingerprint, so a query with no table name can still be allowed.
    def table_of(sql, fingerprint)
      sql[TABLE, 1] || sql[WRITTEN_TABLE, 1] || fingerprint
    end

    def fingerprint(sql)
      PgQuery.fingerprint(sql)
    rescue PgQuery::ParseError
      sql
    end

    # @note The Marginalia comment varies per request and, locally, per calling line.
    def strip_comment(sql)
      sql.sub(%r{\s*/\*.*\*/\s*\z}m, '')
    end

    def normalize(sql)
      PgQuery.normalize(strip_comment(sql))
    rescue PgQuery::ParseError
      sql
    end
  end

  module SessionRecorder
    def process(method, path, **kwargs)
      return super unless RestListRepeatedQueries.watching?(path)

      queries = []
      subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
        next if payload[:cached] || %w[SCHEMA TRANSACTION].include?(payload[:name])
        next if payload[:sql].match?(RestListRepeatedQueries::IGNORED_SQL)

        queries << payload[:sql]
      end

      result = super
      RestListRepeatedQueries.check(request, response, queries)
      result
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
    end
  end
end

ActionDispatch::Integration::Session.prepend(RestListRepeatedQueries::SessionRecorder)

RSpec.configure do |config|
  config.before { |example| RestListRepeatedQueries.current_example = example }
end

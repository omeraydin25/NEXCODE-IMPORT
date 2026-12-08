# frozen_string_literal: true

require 'simplecov'
require 'simplecov-lcov'
require 'undercover/simplecov_formatter'

module SimpleCovEnvCore
  extend self

  def configure_formatter
    require_relative '../scripts/coverage/split_cobertura_formatter'

    SimpleCov::Formatter::LcovFormatter.config.report_with_single_file = true

    SimpleCov.formatters = SimpleCov::Formatter::MultiFormatter.new(formatters)
  end

  def configure_profile
    # Not Tooling::Domains::PATH_PREFIX: requiring it here loads it before SimpleCov starts,
    # which drops tooling/lib/tooling/domains.rb from the coverage report.
    domain = %r{(?:domains/[^/]+/)?}

    SimpleCov.configure do
      # Per-test coverage only keeps line hits; branch tracking makes every per-example read very slow.
      enable_coverage :branch unless ENV['GLCI_PER_TEST_COVERAGE'] == 'true'
      # Records Haml and ERB templates, which Rails compiles with eval.
      enable_coverage_for_eval if ENV['GLCI_PER_TEST_COVERAGE'] == 'true'

      # See https://gitlab.com/gitlab-org/gitlab/-/merge_requests/194688#note_2595596467
      skip %r{^#{domain}(ee/|jh/)?spec/}

      skip %r{^(ee/)?(bin|gems|vendor)}
      skip %r{^(ee/)?db/fixtures/development}
      skip %r{^(ee/)?db/migrate/\d{14}_init_schema\.rb\z}

      group 'Channels',           %r{^#{domain}(ee/)?app/channels}
      group 'Components',         %r{^#{domain}(ee/)?app/components}
      group 'Config',             %r{^(ee/)?config}
      group 'Controllers',        %r{^#{domain}(ee/)?app/controllers}
      group 'Elastic migrations', %r{^(ee/)?elastic}
      group 'Enums',              %r{^#{domain}(ee/)?app/enums}
      group 'Events',             %r{^#{domain}(ee/)?app/events}
      group 'Experiments',        %r{^#{domain}(ee/)?app/experiments}
      group 'Finders',            %r{^#{domain}(ee/)?app/finders}
      group 'Fixtures',           %r{^(ee/)?db/fixtures}
      group 'GraphQL',            %r{^#{domain}(ee/)?app/graphql}
      group 'Helpers',            %r{^#{domain}(ee/)?app/helpers}
      group 'Libraries',          %r{^#{domain}(ee/)?lib}
      group 'Mailers',            %r{^#{domain}(ee/)?app/mailers}
      group 'Metrics server',     %r{^(ee/)?metrics_server}
      group 'Migrations',         %r{^(ee/)?db/(geo/)?(migrate|optional_migrations|post_migrate)}
      group 'Models',             %r{^#{domain}(ee/)?app/models}
      group 'Policies',           %r{^#{domain}(ee/)?app/policies}
      group 'Presenters',         %r{^#{domain}(ee/)?app/presenters}
      group 'Replicators',        %r{^#{domain}(ee/)?app/replicators}
      group 'Seeds',              %r{^(ee/)?db/seeds}
      group 'Serializers',        %r{^#{domain}(ee/)?app/serializers}
      group 'Services',           %r{^#{domain}(ee/)?app/services}
      group 'Sidekiq cluster',    %r{^(ee/)?sidekiq_cluster}
      group 'Tooling',            %r{^(ee/)?(danger|haml_lint|rubocop|scripts|tooling)}
      group 'Uploaders',          %r{^#{domain}(ee/)?app/uploaders}
      group 'Validators',         %r{^#{domain}(ee/)?app/validators}
      group 'Views',              %r{^#{domain}(ee/)?app/views}
      group 'Workers',            %r{^#{domain}(ee/)?app/workers}

      merge_timeout 365 * 24 * 3600
    end
  end

  private

  def formatters
    formatters = [
      SimpleCov::Formatter::SimpleFormatter,
      SplitCoberturaFormatter,
      SimpleCov::Formatter::LcovFormatter,
      # Unlike LCOV, keeps `simplecov:disable` lines as ignored, for scripts/undercoverage.
      SimpleCov::Formatter::Undercover
    ]

    # Skip HTMLFormatter in MRs for performance.
    is_merge_request_ci = ENV['CI_PIPELINE_SOURCE'] == 'merge_request_event'
    formatters << SimpleCov::Formatter::HTMLFormatter unless is_merge_request_ci

    formatters
  end
end

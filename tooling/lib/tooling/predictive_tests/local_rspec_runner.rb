# frozen_string_literal: true

require 'json'
require 'net/http'
require 'open3'
require 'rbconfig'

module Tooling
  module PredictiveTests
    class LocalRspecRunner
      KNAPSACK_REPORT_URL = 'https://gitlab-org.gitlab.io/gitlab/knapsack/report-master.json'

      # @param force [Boolean]
      # @param max_runtime [Float] Estimated runtime budget in seconds
      def initialize(force: false, max_runtime: 300.0)
        @force = force
        @max_runtime = max_runtime
      end

      # @return [Boolean]
      def execute
        changes = changed_files
        return skip('No changes detected. No tests will be run.') if changes.empty?

        specs = predicted_specs(changes)
        return skip('No tests related to the changes were found.') if specs.empty?

        runtimes = spec_runtimes(specs)
        specs = apply_budget(specs, runtimes)
        return skip('No specs fit within --max-rspec-runtime. Raise the budget to run tests.') if specs.empty?

        puts "Testing against:\n#{specs.join("\n")}\nBased on changes in:\n#{changes.join("\n")}"
        estimated_runtime = specs.sum { |spec| runtimes.fetch(spec) }
        if runtimes.values.all?(&:zero?)
          puts 'Estimated runtime unavailable. Running all matched specs without a runtime budget.'
        else
          puts "Estimated runtime: #{estimated_runtime.round(1)} seconds."
        end

        # Run tests if it's enforced, below a confirmation threshold, or confirmed
        return true unless @force || estimated_runtime <= 30 || confirm?

        fast_specs = specs.all? { |spec| File.read(spec).match?(/require ['"]fast_spec_helper['"]/) }
        args = fast_specs ? [] : %w[-r spec_helper]
        system(*rspec_command, *args, *specs)
      end

      private

      # @param changes [Array<String>]
      # @return [Array<String>]
      def predicted_specs(changes)
        capture(
          RbConfig.ruby, 'tooling/bin/predictive_tests',
          '--with-crystalball-mappings', '--with-frontend-fixture-mappings',
          '--mapping-type', 'described_class', '--changed-files', changes.join(' ')
        ).split.uniq.select { |path| path.end_with?('_spec.rb') && File.file?(path) }
      end

      # @return [Array<String>]
      def changed_files
        local = capture('git', 'diff', 'HEAD', '--name-only', '-z').split("\0")
        branch = capture('git', 'diff', 'origin/master...HEAD', '--name-only', '-z').split("\0")
        (local + branch).uniq
      end

      # @param command [Array<String>]
      # @return [String]
      def capture(*command)
        stdout, stderr, status = Open3.capture3(*command)
        raise "#{command.join(' ')} failed: #{stderr}\n#{stdout}" unless status.success?

        stdout
      end

      # @param specs [Array<String>]
      # @return [Hash<String, Float>]
      def spec_runtimes(specs)
        report = knapsack_report
        values = report.values.map(&:to_f).sort
        middle = values.length / 2
        median = values.empty? ? 0.0 : (values[(values.length - 1) / 2] + values[middle]) / 2.0
        # rubocop:disable Rails/IndexWith -- standalone runner does not load ActiveSupport
        specs.to_h { |spec| [spec, report.fetch(spec, median).to_f] }
        # rubocop:enable Rails/IndexWith
      end

      # @return [Hash<String, Numeric>]
      def knapsack_report
        uri = URI(KNAPSACK_REPORT_URL)
        response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 10) do |http|
          http.get(uri.request_uri)
        end
        response.value
        JSON.parse(response.body) # rubocop:disable Gitlab/Json -- standalone tooling without Rails
      rescue StandardError => e
        warn "Knapsack report unavailable; cannot enforce --max-rspec-runtime: #{e.message}"
        {}
      end

      # @param specs [Array<String>]
      # @param runtimes [Hash<String, Float>]
      # @return [Array<String>]
      def apply_budget(specs, runtimes)
        total = runtimes.values.sum
        dropped = []
        specs.sort_by { |spec| -runtimes.fetch(spec) }.each do |spec|
          break if total <= @max_runtime

          dropped << spec
          total -= runtimes.fetch(spec)
        end

        message = "Dropped #{dropped.length} spec(s) to fit --max-rspec-runtime:\n#{dropped.join("\n")}"
        puts message if dropped.any?

        specs - dropped
      end

      # @return [Array<String>]
      def rspec_command
        stdout, _stderr, status = Open3.capture3('mise', 'tasks', 'ls', '--json')
        tasks = status.success? ? JSON.parse(stdout) : [] # rubocop:disable Gitlab/Json -- standalone tooling without Rails
        # The gitlab:rspec task is defined in https://gitlab.com/gitlab-org/gitlab-caproni
        return %w[mise run gitlab:rspec --] if tasks.any? { |task| task['name'] == 'gitlab:rspec' }

        %w[bundle exec rspec]
      rescue Errno::ENOENT
        %w[bundle exec rspec]
      end

      # @return [Boolean]
      def confirm?
        puts 'Are you sure you want to continue? [y/N] '
        $stdin.gets.to_s.strip.match?(/\Ay(?:es)?\z/i)
      end

      # @param message [String]
      # @return [Boolean]
      def skip(message)
        puts message
        true
      end
    end
  end
end

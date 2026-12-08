# frozen_string_literal: true

describe QA::Support::Formatters::CoverbandFormatter do
  include QA::Support::Helpers::StubEnv

  let(:formatter) { described_class.new(StringIO.new) }

  let(:rspec_example_notification) do
    instance_double(RSpec::Core::Notifications::ExampleNotification, example: rspec_example)
  end

  let(:rspec_example) do
    instance_double(
      RSpec::Core::Example,
      file_path: 'create_issue_spec.rb',
      execution_result: instance_double(RSpec::Core::Example::ExecutionResult, status: status),
      metadata: {
        full_description: "Plan",
        location: "#{spec_file}:5",
        example_group: { file_path: spec_file }
      }
    )
  end

  let(:spec_file) { "./qa/specs/features/browser_ui/2_plan/issue/create_issue_spec.rb" }
  let(:shared_example_file) { "./qa/specs/features/shared_examples/audit_event_streaming_shared_examples.rb" }

  let(:gitlab_address) { 'http://gitlab.test.com' }
  let(:api_path) { "#{gitlab_address}/api/v4/internal/coverage" }
  let(:status) { :failed }
  let(:token_header) { { "PRIVATE-TOKEN" => 'token' } }
  let(:logger) { instance_double(ActiveSupport::Logger, debug: true, error: true, info: true, warn: true) }
  let(:api_response) { instance_double(::RestClient::Response, code: code, body: body) }
  let(:code) { 200 }
  let(:body) { '[]' }

  let(:mapping) do
    { "./qa/specs/features/browser_ui/2_plan/issue/create_issue_spec.rb:5": { "test mapping": 1 } }
  end

  # Examples defined in a shared file still belong to the spec file that includes them
  let(:shared_rspec_example) do
    instance_double(
      RSpec::Core::Example,
      file_path: shared_example_file,
      execution_result: instance_double(RSpec::Core::Example::ExecutionResult, status: status),
      metadata: {
        full_description: "Plan",
        location: "#{shared_example_file}:5",
        example_group: {
          file_path: shared_example_file,
          parent_example_group: { file_path: spec_file }
        }
      }
    )
  end

  let(:shared_rspec_example_notification) do
    instance_double(RSpec::Core::Notifications::ExampleNotification, example: shared_rspec_example)
  end

  before do
    stub_env('GITLAB_QA_ADMIN_ACCESS_TOKEN', 'token')

    allow(QA::Runtime::Logger).to receive(:logger).and_return(logger)
    allow(QA::Runtime::Scenario).to receive(:gitlab_address).and_return(gitlab_address)
    allow(::RestClient::Request).to receive(:execute).and_return(api_response)
  end

  context 'with start' do
    let(:start_notification) { instance_double(RSpec::Core::Notifications::StartNotification) }

    before do
      allow(formatter).to receive(:sleep)
    end

    context 'when the runtime bucket is already below the threshold' do
      it 'waits for in-flight reports before reading back, and logs the remaining count',
        :aggregate_failures do
        formatter.start(start_notification)

        expect(formatter).to have_received(:sleep).with(described_class::WAIT_FOR_COVERBAND_REPORTING_SECONDS).once
        expect(logger).to have_received(:info).with("Cleared boot coverage data on #{api_path}, 0 files remaining").once
      end
    end

    context 'when boot coverage keeps coming back' do
      let(:body) do
        ([nil] * described_class::MAX_REMAINING_CODE_PATHS_AFTER_CLEAR).each_with_index.to_h { |_, i| [i, {}] }.to_json
      end

      it 'retries up to the attempt limit without raising' do
        formatter.start(start_notification)

        expect(::RestClient::Request).to have_received(:execute)
          .exactly(2 * described_class::BOOT_COVERAGE_CLEAR_ATTEMPTS).times
      end
    end

    context 'when the coverage endpoint is not deployed' do
      let(:code) { 404 }

      it 'gives up after one attempt and does not report a successful clear', :aggregate_failures do
        formatter.start(start_notification)

        expect(::RestClient::Request).to have_received(:execute).twice
        expect(logger).to have_received(:warn)
          .with("Coverage API is not available on #{api_path}, its coverage will not be mapped").once
        expect(logger).not_to have_received(:info).with(/Cleared boot coverage data/)
      end
    end
  end

  context 'with example_started' do
    context 'when success response' do
      it 'logs coverage cleared', :aggregate_failures do
        formatter.example_started(rspec_example_notification)

        expect(logger).to have_received(:info).with("Cleared coverage data on #{api_path}").once
      end
    end

    context 'with failure response' do
      let(:code) { 401 }

      before do
        allow(QA::Support::Retrier).to receive(:retry_until).and_wrap_original do |method, *_args, &block|
          method.call(max_attempts: 1, &block)
        end
      end

      it 'logs error message' do
        formatter.example_started(rspec_example_notification)

        expect(logger).to have_received(:error)
          .with("Failed to clear coverage on #{api_path}, code: #{code}, body: #{body}").once
      end
    end

    context 'when the request gets no response' do
      before do
        allow(::RestClient::Request).to receive(:execute).and_raise(Errno::ECONNREFUSED)
        allow(QA::Support::Retrier).to receive(:retry_until).and_wrap_original do |method, *_args, &block|
          method.call(max_attempts: 1, &block)
        end
      end

      it 'logs the error without raising' do
        expect { formatter.example_started(rspec_example_notification) }.not_to raise_error
        expect(logger).to have_received(:error).with("Failed to clear coverage on #{api_path}, code: , body: ")
      end
    end
  end

  context 'when example finished' do
    before do
      allow(formatter).to receive(:sleep)
    end

    context 'with success response and non empty coverage' do
      let(:status) { :passed }
      let(:body) { '{"app/models/user.rb":{"1":5,"2":10},"app/controllers/application_controller.rb":{"1":3}}' }

      it 'waits for the last coverage flush before reading it', :aggregate_failures do
        formatter.example_finished(rspec_example_notification)

        expect(formatter).to have_received(:sleep).with(described_class::WAIT_FOR_EXAMPLE_COVERAGE_SECONDS)
          .ordered
        expect(::RestClient::Request).to have_received(:execute).ordered
      end

      it 'logs success message and does not log any errors' do
        formatter.example_finished(rspec_example_notification)

        expect(logger).not_to have_received(:error)
        expect(logger).to have_received(:info).with("Fetched coverage data from #{api_path}, 2 files").once
      end

      it 'stores coverage under the spec file rather than the example location' do
        formatter.example_finished(rspec_example_notification)

        expect(formatter.send(:full_coverage_by_example).keys).to eq([spec_file])
      end

      context 'when the example comes from a shared example file' do
        it 'stores coverage under the spec file that includes it' do
          formatter.example_finished(shared_rspec_example_notification)

          expect(formatter.send(:full_coverage_by_example).keys).to eq([spec_file])
        end
      end

      context 'when several examples run from the same spec file' do
        it 'sums their line hits instead of keeping only the last one' do
          formatter.example_finished(rspec_example_notification)
          formatter.example_finished(shared_rspec_example_notification)

          expect(formatter.send(:full_coverage_by_example)).to eq({
            spec_file => {
              "app/models/user.rb" => { "1" => 10, "2" => 20 },
              "app/controllers/application_controller.rb" => { "1" => 6 }
            }
          })
        end
      end
    end

    context 'with failure response' do
      let(:status) { :passed }
      let(:code) { 401 }

      before do
        allow(QA::Support::Retrier).to receive(:retry_until).and_wrap_original do |method, *_args, &block|
          method.call(max_attempts: 1, &block)
        end
      end

      it 'logs error message' do
        formatter.example_finished(rspec_example_notification)

        expect(logger).to have_received(:error)
          .with("Failed to fetch coverage data from #{api_path}, code: #{code}, body: #{body}")
          .once
      end
    end

    context 'when the request gets no response' do
      let(:status) { :passed }

      before do
        allow(::RestClient::Request).to receive(:execute).and_raise(Errno::ECONNREFUSED)
      end

      it 'logs the error without raising' do
        expect { formatter.example_finished(rspec_example_notification) }.not_to raise_error
        expect(logger).to have_received(:error).with("Failed to fetch coverage data from #{api_path}, code: , body: ")
      end
    end
  end

  context 'with an OIDC consumer' do
    let(:consumer_address) { 'http://consumer.test.com' }
    let(:consumer_api_path) { "#{consumer_address}/api/v4/internal/coverage" }
    let(:status) { :passed }
    let(:body) { '{"app/models/user.rb":{"1":1}}' }
    let(:consumer_code) { 200 }
    let(:consumer_body) { '{"app/models/user.rb":{"1":2},"lib/gitlab/auth/o_auth/user.rb":{"3":1}}' }
    let(:consumer_response) do
      instance_double(::RestClient::Response, code: consumer_code, body: consumer_body)
    end

    before do
      stub_env('QA_OIDC_CONSUMER_URL', consumer_address)
      allow(formatter).to receive(:sleep)
      allow(::RestClient::Request).to receive(:execute)
        .with(hash_including(url: consumer_api_path)).and_return(consumer_response)
    end

    it 'adds the consumer coverage to the same spec file' do
      formatter.example_finished(rspec_example_notification)

      expect(formatter.send(:full_coverage_by_example)).to eq({
        spec_file => {
          "app/models/user.rb" => { "1" => 3 },
          "lib/gitlab/auth/o_auth/user.rb" => { "3" => 1 }
        }
      })
    end

    context 'when the consumer has no coverage API' do
      let(:consumer_code) { 404 }

      it 'stops calling the consumer after start' do
        formatter.start(instance_double(RSpec::Core::Notifications::StartNotification))
        formatter.example_started(rspec_example_notification)

        expect(::RestClient::Request).to have_received(:execute)
          .with(hash_including(method: :delete, url: consumer_api_path)).once
        expect(::RestClient::Request).to have_received(:execute)
          .with(hash_including(method: :delete, url: api_path)).twice
      end
    end
  end

  context 'when save_coverage_data is called' do
    let(:mapping_file_pattern) { "test-code-paths-mapping-job-name" }
    let(:coverage_file_pattern) { "coverband-coverage-job-name" }
    let(:full_coverage) do
      {
        "./qa/specs/features/browser_ui/2_plan/issue/create_issue_spec.rb:5" => {
          "app/models/user.rb" => { "1" => "5" }
        }
      }
    end

    before do
      stub_env('CI_JOB_NAME_SLUG', 'job-name')
      allow(formatter).to receive(:full_coverage_by_example).and_return(full_coverage)
    end

    context 'with coverage data present' do
      before do
        allow(::File).to receive(:write)
      end

      it 'writes both mapping and full coverage files' do
        formatter.send(:save_coverage_data)

        expect(::File).to have_received(:write).with(/#{mapping_file_pattern}/, anything).once
        expect(::File).to have_received(:write).with(/#{coverage_file_pattern}/, full_coverage.to_json).once
        expect(logger).to have_received(:info).with(/Saved test coverage mapping data to \S+\.json/).once
        expect(logger).to have_received(:info).with(/Saved full Coverband coverage data to \S+\.json/).once
      end
    end

    context 'with empty coverage data' do
      before do
        allow(formatter).to receive(:full_coverage_by_example).and_return({})
        allow(::File).to receive(:write)
      end

      it 'writes an empty mapping file only', :aggregate_failures do
        formatter.send(:save_coverage_data)

        expect(::File).to have_received(:write).with(/#{mapping_file_pattern}-\h{12}\.json/, "{}").once
        expect(::File).not_to have_received(:write).with(/#{coverage_file_pattern}/, anything)
        expect(logger).to have_received(:info).with(/No coverage collected, saved empty test coverage mapping/).once
      end
    end

    context 'when writing to file throws an error' do
      before do
        allow(::File).to receive(:write).and_raise("some error")
      end

      it 'logs error message' do
        formatter.send(:save_coverage_data)

        expect(logger).to have_received(:error)
          .with("Failed to save coverage data, error: some error")
          .once
      end
    end
  end
end

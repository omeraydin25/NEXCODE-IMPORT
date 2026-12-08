# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'geo:tools rake tasks', feature_category: :geo_replication do
  include RakeHelpers

  before_all do
    Rake.application.rake_require 'tasks/geo/tools'
    Rake::Task.define_task(:gitlab_environment)
  end

  describe 'geo:tools:cleanup_check' do
    it 'checks the whole catalog when no key is given' do
      expect(Gitlab::Geo::Tools).to receive(:cleanup_check).with(nil, output_format: 'text', min_retry_count: nil)

      run_rake_task('geo:tools:cleanup_check')
    end

    it 'checks a single error when a key is given' do
      known_error = instance_double(Geo::Tools::KnownError)
      allow(Geo::Tools::KnownErrors).to receive(:find)
        .with('file_missing_on_primary', min_retry_count: nil).and_return(known_error)

      expect(Gitlab::Geo::Tools).to receive(:cleanup_check)
        .with(known_error, output_format: 'text', min_retry_count: nil)

      run_rake_task('geo:tools:cleanup_check', 'file_missing_on_primary')
    end

    it 'aborts for an unknown key' do
      expect(Gitlab::Geo::Tools).not_to receive(:cleanup_check)

      expect { run_rake_task('geo:tools:cleanup_check', 'nope') }
        .to raise_error(SystemExit, /Unknown error key: nope/)
    end

    it 'passes MIN_RETRY_COUNT as an integer' do
      stub_env('MIN_RETRY_COUNT', '3')

      expect(Gitlab::Geo::Tools).to receive(:cleanup_check).with(nil, output_format: 'text', min_retry_count: 3)

      run_rake_task('geo:tools:cleanup_check')
    end

    it 'passes format json when FORMAT=json' do
      stub_env('FORMAT', 'json')

      expect(Gitlab::Geo::Tools).to receive(:cleanup_check).with(nil, output_format: 'json', min_retry_count: nil)

      run_rake_task('geo:tools:cleanup_check')
    end

    it 'aborts with the module error message for an unsupported FORMAT' do
      stub_env('FORMAT', 'xml')

      expect(Gitlab::Geo::Tools).to receive(:cleanup_check)
        .with(nil, output_format: 'xml', min_retry_count: nil)
        .and_raise(Gitlab::Geo::Tools::UnsupportedFormatError.new(:xml))

      expect { run_rake_task('geo:tools:cleanup_check') }
        .to raise_error(SystemExit, /Unsupported format: xml/)
    end
  end

  describe 'geo:tools:resolve' do
    let(:known_error) { instance_double(Geo::Tools::KnownError) }

    before do
      allow(Geo::Tools::KnownErrors).to receive(:find)
        .with('url_blocked', any_args).and_return(known_error)
    end

    it 'finds the error and delegates to the module, dry run by default' do
      expect(Gitlab::Geo::Tools).to receive(:resolve).with(known_error, dry_run: true, limit: nil)

      run_rake_task('geo:tools:resolve', 'url_blocked')
    end

    it 'passes dry_run: false when DRY_RUN=false' do
      stub_env('DRY_RUN', 'false')

      expect(Gitlab::Geo::Tools).to receive(:resolve).with(known_error, dry_run: false, limit: nil)

      run_rake_task('geo:tools:resolve', 'url_blocked')
    end

    it 'passes LIMIT as an integer' do
      stub_env('LIMIT', '10')

      expect(Gitlab::Geo::Tools).to receive(:resolve).with(known_error, dry_run: true, limit: 10)

      run_rake_task('geo:tools:resolve', 'url_blocked')
    end

    it 'aborts when LIMIT is not a number' do
      stub_env('LIMIT', 'abc')

      expect(Gitlab::Geo::Tools).not_to receive(:resolve)

      expect { run_rake_task('geo:tools:resolve', 'url_blocked') }
        .to raise_error(SystemExit, /LIMIT must be a positive integer/)
    end

    it 'aborts when LIMIT is zero' do
      stub_env('LIMIT', '0')

      expect(Gitlab::Geo::Tools).not_to receive(:resolve)

      expect { run_rake_task('geo:tools:resolve', 'url_blocked') }
        .to raise_error(SystemExit, /LIMIT must be a positive integer/)
    end

    it 'aborts when LIMIT is negative' do
      stub_env('LIMIT', '-5')

      expect(Gitlab::Geo::Tools).not_to receive(:resolve)

      expect { run_rake_task('geo:tools:resolve', 'url_blocked') }
        .to raise_error(SystemExit, /LIMIT must be a positive integer/)
    end

    it 'passes MIN_RETRY_COUNT through to the resolution' do
      stub_env('MIN_RETRY_COUNT', '7')

      expect(Geo::Tools::KnownErrors).to receive(:find)
        .with('url_blocked', min_retry_count: 7, recovery_dump_dir: nil, types: nil)
        .and_return(known_error)
      expect(Gitlab::Geo::Tools).to receive(:resolve).with(known_error, dry_run: true, limit: nil)

      run_rake_task('geo:tools:resolve', 'url_blocked')
    end

    # 0 is the operator's way to ask for no retry-count gate, so it must survive validation.
    it 'accepts MIN_RETRY_COUNT=0' do
      stub_env('MIN_RETRY_COUNT', '0')

      expect(Geo::Tools::KnownErrors).to receive(:find)
        .with('url_blocked', min_retry_count: 0, recovery_dump_dir: nil, types: nil)
        .and_return(known_error)
      expect(Gitlab::Geo::Tools).to receive(:resolve).with(known_error, dry_run: true, limit: nil)

      run_rake_task('geo:tools:resolve', 'url_blocked')
    end

    it 'passes RECOVERY_DUMP_DIR through to the resolution' do
      stub_env('RECOVERY_DUMP_DIR', '/var/tmp/geo')

      expect(Geo::Tools::KnownErrors).to receive(:find)
        .with('url_blocked', min_retry_count: nil, recovery_dump_dir: '/var/tmp/geo', types: nil)
        .and_return(known_error)
      expect(Gitlab::Geo::Tools).to receive(:resolve).with(known_error, dry_run: true, limit: nil)

      run_rake_task('geo:tools:resolve', 'url_blocked')
    end

    it 'passes TYPES through as a list of names' do
      stub_env('TYPES', 'pipeline_artifact, pipeline_artifact,,pipeline_artifact')

      expect(Geo::Tools::KnownErrors).to receive(:find)
        .with('url_blocked', min_retry_count: nil, recovery_dump_dir: nil,
          types: %w[pipeline_artifact])
        .and_return(known_error)
      expect(Gitlab::Geo::Tools).to receive(:resolve).with(known_error, dry_run: true, limit: nil)

      run_rake_task('geo:tools:resolve', 'url_blocked')
    end

    it 'aborts for an unknown type and lists the valid ones' do
      stub_env('TYPES', 'pipeline_artifact,nope')

      expect(Gitlab::Geo::Tools).not_to receive(:resolve)

      expect { run_rake_task('geo:tools:resolve', 'url_blocked') }
        .to raise_error(SystemExit, /unknown types: nope\. Valid types: /)
    end

    it 'aborts when MIN_RETRY_COUNT is not a number' do
      stub_env('MIN_RETRY_COUNT', 'abc')

      expect(Gitlab::Geo::Tools).not_to receive(:resolve)

      expect { run_rake_task('geo:tools:resolve', 'url_blocked') }
        .to raise_error(SystemExit, /MIN_RETRY_COUNT must be a non-negative integer/)
    end

    it 'aborts when MIN_RETRY_COUNT is negative' do
      stub_env('MIN_RETRY_COUNT', '-1')

      expect(Gitlab::Geo::Tools).not_to receive(:resolve)

      expect { run_rake_task('geo:tools:resolve', 'url_blocked') }
        .to raise_error(SystemExit, /MIN_RETRY_COUNT must be a non-negative integer/)
    end

    context 'with an unknown key' do
      before do
        allow(Geo::Tools::KnownErrors).to receive(:find).with('nope', any_args).and_return(nil)
      end

      it 'aborts without calling the module' do
        expect(Gitlab::Geo::Tools).not_to receive(:resolve)

        expect { run_rake_task('geo:tools:resolve', 'nope') }
          .to raise_error(SystemExit, /Unknown error key/)
      end
    end
  end

  describe 'geo:tools:mark_object_storage_registries_synced', :silence_stdout do
    let(:service) { instance_double(Geo::BulkRegistryMarkService, result: { units: 1 }) }
    let(:env) { { 'GEO_NODE_NAME' => 'secondary', 'CUTOFF' => '2026-11-01T10:00:00Z' } }

    before do
      stub_licensed_features(geo: true)
      stub_env(env)
      allow(Geo::BulkRegistryMarkService).to receive(:new).and_return(service)
      allow(service).to receive(:execute)
    end

    def run_task
      run_rake_task('geo:tools:mark_object_storage_registries_synced')
    end

    it 'runs read only by default on every data type and prints one RESULT line' do
      expect { run_task }.to output(/^RESULT {"units":1}$/).to_stdout

      expect(Geo::BulkRegistryMarkService).to have_received(:new).with(
        geo_node_name: 'secondary', data_types: Gitlab::Geo::BulkRegistryMark::DATA_TYPES.keys,
        cutoff: Time.utc(2026, 11, 1, 10), shard_index: 0, shard_count: 1, write: false, match_all_rows: false
      )
    end

    context 'with shard, data type and DRY_RUN=false settings' do
      let(:env) do
        super().merge('SHARD_INDEX' => '2', 'SHARD_COUNT' => '8', 'DATA_TYPES' => 'job_artifact', 'DRY_RUN' => 'false')
      end

      it 'passes them to the service' do
        run_task

        expect(Geo::BulkRegistryMarkService).to have_received(:new)
          .with(hash_including(data_types: %w[job_artifact], shard_index: 2, shard_count: 8, write: true))
      end
    end

    it 'stays read only for any DRY_RUN value but false' do
      stub_env('DRY_RUN' => 'no')

      run_task

      expect(Geo::BulkRegistryMarkService).to have_received(:new).with(hash_including(write: false))
    end

    it 'aborts when the license does not include Geo' do
      stub_licensed_features(geo: false)

      expect { run_task }.to raise_error(SystemExit).and output(/not supported with this license/).to_stderr
      expect(Geo::BulkRegistryMarkService).not_to have_received(:new)
    end

    it 'refuses MATCH_ALL_ROWS with DRY_RUN=false' do
      stub_env('DRY_RUN' => 'false', 'MATCH_ALL_ROWS' => 'true')

      expect { run_task }.to raise_error(SystemExit).and output(/read-only/).to_stderr
    end

    it 'strips spaces around data types' do
      stub_env('DATA_TYPES' => 'job_artifact, pipeline_artifact,')

      run_task

      expect(Geo::BulkRegistryMarkService).to have_received(:new)
        .with(hash_including(data_types: %w[job_artifact pipeline_artifact]))
    end

    it 'accepts a cutoff with an offset' do
      stub_env('CUTOFF' => '2026-11-01T12:00:00+02:00')

      run_task

      expect(Geo::BulkRegistryMarkService).to have_received(:new)
        .with(hash_including(cutoff: Time.utc(2026, 11, 1, 10)))
    end

    using RSpec::Parameterized::TableSyntax

    where(:name, :value, :message) do
      'GEO_NODE_NAME' | nil                    | /Set GEO_NODE_NAME/
      'CUTOFF'        | nil                    | /Set CUTOFF/
      'CUTOFF'        | '2026-11-01T10:00:00'  | /Set CUTOFF/
      'CUTOFF'        | '2026-13-01T10:00:00Z' | /not an ISO 8601 time/
      'CUTOFF'        | '2026-11-01'           | /not an ISO 8601 time/
      'CUTOFF'        | '2999-01-01T00:00:00Z' | /CUTOFF is in the future/
      'SHARD_INDEX'   | 'one'                  | /SHARD_INDEX must be a non-negative integer/
      'SHARD_INDEX'   | '-1'                   | /SHARD_INDEX must be a non-negative integer/
      'SHARD_INDEX'   | '1'                    | /SHARD_INDEX must be below SHARD_COUNT \(1\)/
      'SHARD_COUNT'   | '1.5'                  | /SHARD_COUNT must be a positive integer/
      'SHARD_COUNT'   | '0'                    | /SHARD_COUNT must be a positive integer/
    end

    with_them do
      it 'aborts before running the service' do
        stub_env(name => value)

        expect { run_task }.to raise_error(SystemExit).and output(message).to_stderr
        expect(Geo::BulkRegistryMarkService).not_to have_received(:new)
      end
    end

    it 'prints the RESULT line with the error when the service raises' do
      allow(service).to receive(:execute).and_raise(StandardError, 'boom')

      expect { run_task }.to raise_error(StandardError, 'boom')
        .and output(/^RESULT {"units":1,"error":"StandardError: boom"}$/).to_stdout
    end
  end
end

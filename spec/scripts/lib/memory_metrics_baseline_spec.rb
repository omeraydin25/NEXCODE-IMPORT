# frozen_string_literal: true

require 'fast_spec_helper'
require 'webmock/rspec'
require_relative '../../../scripts/lib/memory_metrics_baseline'

RSpec.describe MemoryMetricsBaseline, feature_category: :tooling do
  let(:token) { 'secret-token' }
  let(:graphql_url) { 'https://gitlab.example.com/api/graphql' }
  let(:artifact_url) { job_artifact_url(456) }
  let(:metrics) { metrics_with(1443.2) }
  # Newest first, like the pipelines in the GraphQL response.
  let(:successful_jobs) { { 456 => 1443.2, 457 => 1450.0, 458 => 1440.0, 459 => 1500.0, 460 => 1441.0, 461 => 9999.0 } }

  let(:pipelines) do
    [
      { 'job' => nil },
      { 'job' => { 'id' => 'gid://gitlab/Ci::Build/123', 'status' => 'FAILED' } },
      *successful_jobs.keys.map { |id| { 'job' => { 'id' => "gid://gitlab/Ci::Build/#{id}", 'status' => 'SUCCESS' } } }
    ]
  end

  let(:env) do
    {
      'PROJECT_TOKEN_FOR_CI_SCRIPTS_API_USAGE' => token,
      'CI_COMMIT_REF_NAME' => 'feature-branch',
      'CI_DEFAULT_BRANCH' => 'master',
      'CI_SERVER_URL' => 'https://gitlab.example.com',
      'CI_API_V4_URL' => 'https://gitlab.example.com/api/v4',
      'CI_PROJECT_ID' => '278964',
      'CI_PROJECT_PATH' => 'gitlab-org/gitlab',
      'CI_JOB_NAME' => 'memory-on-boot'
    }
  end

  before do
    stub_const('ENV', env)

    stub_request(:post, graphql_url)
      .to_return(status: 200, body: { data: { project: { pipelines: { nodes: pipelines } } } }.to_json)
    successful_jobs.each do |id, value|
      stub_request(:get, job_artifact_url(id)).to_return(status: 200, body: metrics_with(value))
    end
  end

  def job_artifact_url(id)
    "https://gitlab.example.com/api/v4/projects/278964/jobs/#{id}/artifacts/metrics.txt"
  end

  def metrics_with(value)
    <<~METRICS
      # TYPE test_memory_mb gauge
      # UNIT test_memory_mb mebibytes
      test_memory_mb #{value}
      other_memory_mb 12
    METRICS
  end

  describe '.fetch' do
    it 'returns the median of each metric from the latest successful default branch jobs' do
      expect(described_class.fetch).to eq('test_memory_mb' => 1443.2, 'other_memory_mb' => 12.0)
    end

    it 'only downloads the metrics of the latest jobs to compare with' do
      described_class.fetch

      expect(WebMock).not_to have_requested(:get, job_artifact_url(461))
    end

    context 'with fewer successful jobs than it compares with' do
      let(:successful_jobs) { { 456 => 1443.2, 457 => 1450.0 } }

      it 'returns the median of the jobs there are' do
        expect(described_class.fetch).to include('test_memory_mb' => 1446.6)
      end
    end

    it 'looks up the job on the default branch with the token' do
      described_class.fetch

      expect(WebMock).to have_requested(:post, graphql_url).with(
        headers: { 'Authorization' => "Bearer #{token}" },
        body: hash_including(variables: { path: 'gitlab-org/gitlab', ref: 'master', job: 'memory-on-boot' })
      )
      expect(WebMock).to have_requested(:get, artifact_url).with(headers: { 'PRIVATE-TOKEN' => token })
    end

    context 'when the artifact redirects to object storage' do
      let(:storage_url) { 'https://storage.example.com/metrics.txt?signed=1' }

      before do
        stub_request(:get, artifact_url).to_return(status: 302, headers: { 'Location' => storage_url })
        stub_request(:get, storage_url).to_return(status: 200, body: metrics)
      end

      it 'follows the redirect without sending the token' do
        expect(described_class.fetch).to include('test_memory_mb' => 1443.2)
        expect(WebMock).to(have_requested(:get, storage_url).with { |req| !req.headers.key?('Private-Token') })
      end
    end

    context 'when the artifact redirects within the GitLab host' do
      let(:redirect_url) { 'https://gitlab.example.com/api/v4/projects/278964/jobs/456/artifacts/other.txt' }

      before do
        stub_request(:get, artifact_url).to_return(status: 302, headers: { 'Location' => redirect_url })
        stub_request(:get, redirect_url).to_return(status: 200, body: metrics)
      end

      it 'keeps sending the token' do
        expect(described_class.fetch).to include('test_memory_mb' => 1443.2)
        expect(WebMock).to have_requested(:get, redirect_url).with(headers: { 'PRIVATE-TOKEN' => token })
      end
    end

    context 'when the job lookup fails' do
      before do
        stub_request(:post, graphql_url).to_return(status: 500)
      end

      it 'warns and returns nil without downloading anything' do
        expect { expect(described_class.fetch).to be_nil }
          .to output("Could not get the master metrics to compare with (HTTP 500)\n").to_stderr
        expect(WebMock).not_to have_requested(:get, artifact_url)
      end
    end

    context 'when running on the default branch' do
      let(:env) { super().merge('CI_COMMIT_REF_NAME' => 'master') }

      it 'returns nil without any requests' do
        expect(described_class.fetch).to be_nil
        expect(WebMock).not_to have_requested(:post, graphql_url)
      end
    end

    context 'without a token' do
      let(:token) { '' }

      it 'returns nil without any requests' do
        expect(described_class.fetch).to be_nil
        expect(WebMock).not_to have_requested(:post, graphql_url)
      end
    end

    context 'when no recent default branch job succeeded' do
      let(:pipelines) do
        [{ 'job' => nil }, { 'job' => { 'id' => 'gid://gitlab/Ci::Build/123', 'status' => 'FAILED' } }]
      end

      it 'returns nil without downloading anything' do
        expect(described_class.fetch).to be_nil
        expect(WebMock).not_to have_requested(:get, artifact_url)
      end
    end

    context 'when the artifact request fails' do
      before do
        stub_request(:get, artifact_url).to_return(status: 404)
      end

      it 'warns once and returns nil without downloading the rest' do
        expect { expect(described_class.fetch).to be_nil }
          .to output("Could not get the master metrics to compare with (HTTP 404)\n").to_stderr
        expect(WebMock).not_to have_requested(:get, job_artifact_url(457))
      end
    end

    context 'when the request raises an error' do
      before do
        stub_request(:post, graphql_url).to_raise(SocketError.new("failed for #{token}"))
      end

      it 'warns with the error class only, so the token is never logged' do
        expect { expect(described_class.fetch).to be_nil }
          .to output("Could not get the master metrics to compare with (SocketError)\n").to_stderr
      end
    end
  end

  describe '.parse' do
    it 'ignores comments, blank lines and non-numeric values' do
      text = "# TYPE a gauge\n\na 1.5\nb not-a-number\nc -2\n"

      expect(described_class.parse(text)).to eq('a' => 1.5, 'c' => -2.0)
    end
  end
end

# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::BulkRegistryMark::Preflight, feature_category: :geo_replication do
  include EE::GeoHelpers

  let_it_be(:primary) { create(:geo_node, :primary) }
  let(:secondary) { create(:geo_node, :secondary, name: 'secondary-site', sync_object_storage: true) }
  let(:geo_node_name) { 'secondary-site' }
  let(:data_types) { %w[job_artifact pipeline_artifact merge_request_diff] }

  subject(:check!) { described_class.new(geo_node_name: geo_node_name, data_types: data_types).check! }

  before do
    stub_current_geo_node(secondary)

    [JobArtifactUploader, Ci::PipelineArtifactUploader, ExternalDiffUploader].each do |uploader|
      allow(uploader).to receive_messages(
        object_store_enabled?: true,
        object_store_config: instance_double(ObjectStorage::Config, aws?: true)
      )
    end
  end

  it 'passes when Geo would sync every data type on this site' do
    expect { check! }.not_to raise_error
  end

  context 'when this site is the primary' do
    before do
      stub_current_geo_node(primary)
    end

    it { expect { check! }.to raise_error(described_class::Error, /not a Geo secondary/) }
  end

  context 'when this site is not a Geo site' do
    before do
      stub_current_geo_node(nil)
    end

    it { expect { check! }.to raise_error(described_class::Error, /not a Geo secondary/) }
  end

  context 'when the node name does not match' do
    let(:geo_node_name) { 'another-site' }

    it { expect { check! }.to raise_error(described_class::Error, /GEO_NODE_NAME is "another-site"/) }
  end

  context 'when sync_object_storage is off' do
    let(:secondary) { create(:geo_node, :secondary, name: 'secondary-site', sync_object_storage: false) }

    it { expect { check! }.to raise_error(described_class::Error, /sync_object_storage/) }
  end

  context 'when selective sync is enabled' do
    let(:secondary) do
      create(:geo_node, :secondary, name: 'secondary-site', sync_object_storage: true,
        selective_sync_type: 'namespaces', namespaces: [create(:group)])
    end

    it { expect { check! }.to raise_error(described_class::Error, /Selective sync/) }
  end

  context 'when replication is disabled for a data type' do
    before do
      allow(Geo::PipelineArtifactReplicator).to receive(:replication_enabled?).and_return(false)
    end

    it { expect { check! }.to raise_error(described_class::Error, /Replication is disabled for pipeline_artifact/) }
  end

  context 'when verification is disabled for a data type' do
    before do
      allow(Geo::JobArtifactReplicator).to receive(:verification_enabled?).and_return(false)
    end

    it { expect { check! }.to raise_error(described_class::Error, /Verification is disabled for job_artifact/) }
  end

  context 'when a data type is mutable' do
    before do
      allow_next_instance_of(Geo::MergeRequestDiffReplicator) do |replicator|
        allow(replicator).to receive(:immutable?).and_return(false)
      end
    end

    it { expect { check! }.to raise_error(described_class::Error, /merge_request_diff is mutable/) }
  end

  context 'when object storage is not enabled for a data type' do
    before do
      allow(ExternalDiffUploader).to receive(:object_store_enabled?).and_return(false)
    end

    it { expect { check! }.to raise_error(described_class::Error, /not enabled for merge_request_diff/) }
  end

  context 'when object storage is not S3' do
    before do
      allow(JobArtifactUploader).to receive(:object_store_config)
        .and_return(instance_double(ObjectStorage::Config, aws?: false))
    end

    it { expect { check! }.to raise_error(described_class::Error, /not S3/) }
  end

  context 'with an unknown data type' do
    let(:data_types) { %w[lfs_object] }

    it { expect { check! }.to raise_error(described_class::Error, /Unknown data type "lfs_object"/) }
  end
end

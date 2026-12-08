# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::ExternalAuditEventDestination, feature_category: :audit_events do
  subject(:destination) { build(:external_audit_event_destination) }

  let_it_be(:group) { create(:group) }

  describe 'Associations' do
    it 'belongs to a group' do
      expect(subject.group).not_to be_nil
    end

    it { is_expected.to have_one(:namespace_filter) }
  end

  describe 'Validations' do
    it { is_expected.to have_db_column(:verification_token).of_type(:text) }
    it { is_expected.to have_many(:headers).class_name('AuditEvents::Streaming::Header') }

    context 'with headers limit' do
      before do
        stub_const('AuditEvents::CustomHttpExternallyDestinationable::MAXIMUM_HEADER_COUNT', 3)
        create_list(:audit_events_streaming_header, 3, external_audit_event_destination: subject)
      end

      it 'can have the maximum number of headers' do
        expect(subject).to be_valid
      end

      it 'can have no more than the maximum number of headers' do
        create(:audit_events_streaming_header, external_audit_event_destination: subject)

        expect(subject).not_to be_valid
        expect(subject.errors.full_messages).to contain_exactly('Headers are limited to 3 per destination')
      end
    end

    context 'for verification_token uniqueness' do
      let(:group_2) { create(:group) }

      it 'validates uniqueness scoped to namespace' do
        create(:external_audit_event_destination, group: group, verification_token: 'token123456789012345')
        destination2 = build(:external_audit_event_destination, group: group,
          verification_token: 'token123456789012345')

        expect(destination2).not_to be_valid
        expect(destination2.errors[:verification_token]).to include('has already been taken')
      end

      it 'allows same token in different namespaces' do
        create(:external_audit_event_destination, group: group, verification_token: 'token123456789012345')
        destination = build(:external_audit_event_destination, group: group_2,
          verification_token: 'token123456789012345')

        expect(destination).to be_valid
      end
    end

    context 'for destination_url' do
      let_it_be(:group_2) { create(:group) }

      it 'does not create destination with same url for a group' do
        create(:external_audit_event_destination, destination_url: 'http://example.com', group: group)
        destination = build(:external_audit_event_destination, destination_url: 'http://example.com', group: group)

        expect(destination).not_to be_valid
        expect(destination.errors.full_messages).to include('Destination url has already been taken')
      end

      it 'creates destination with same url for different groups' do
        create(:external_audit_event_destination, destination_url: 'http://example.com', group: group)
        destination = build(:external_audit_event_destination, destination_url: 'http://example.com', group: group_2)

        expect(destination).to be_valid
      end
    end

    it 'validates uniqueness of name scoped to namespace' do
      create(:external_audit_event_destination, name: 'Test Destination', group: group)
      destination = build(:external_audit_event_destination, name: 'Test Destination', group: group)

      expect(destination).not_to be_valid
      expect(destination.errors.full_messages).to include('Name has already been taken')
    end
  end

  describe '#headers_hash' do
    subject { destination.headers_hash }

    context "when destination has 2 headers" do
      before do
        create(:audit_events_streaming_header, external_audit_event_destination: destination, key: 'X-GitLab-Hello')
        create(:audit_events_streaming_header, external_audit_event_destination: destination, key: 'X-GitLab-World')
        create(:audit_events_streaming_header, external_audit_event_destination: destination, key: 'X-GitLab-Inactive',
          active: false)
      end

      it 'return active headers' do
        is_expected.to eq({ 'X-GitLab-Hello' => 'bar',
                            'X-GitLab-World' => 'bar',
                            'X-Gitlab-Event-Streaming-Token' => destination.verification_token })
      end
    end

    it 'must have a unique destination_url', :aggregate_failures do
      create(:external_audit_event_destination, destination_url: 'http://example.com/1', group: group)
      dup = build(:external_audit_event_destination, destination_url: 'http://example.com/1', group: group)

      expect(dup).to be_invalid
      expect(dup.errors.full_messages).to include('Destination url has already been taken')
    end

    it 'must not have any parents', :aggregate_failures do
      destination = build(:external_audit_event_destination, group: create(:group, :nested))

      expect(destination).to be_invalid
      expect(destination.errors.full_messages).to include('Group must not be a subgroup')
    end
  end

  it_behaves_like 'includes Limitable concern' do
    subject { build(:external_audit_event_destination, group: group) }
  end

  it_behaves_like 'includes CustomHttpExternallyDestinationable concern' do
    subject(:destination) { build(:external_audit_event_destination, group: group) }

    let_it_be(:destination_without_verification_token) do
      create(:external_audit_event_destination, verification_token: nil, group: group)
    end
  end

  it_behaves_like 'includes ExternallyCommonDestinationable concern' do
    let(:model_factory_name) { :external_audit_event_destination }
  end

  it_behaves_like 'includes GroupStreamDestinationMappable concern',
    let(:model_factory_name) { :external_audit_event_destination }

  it_behaves_like 'includes Activatable concern' do
    let(:model_factory_name) { :external_audit_event_destination }
  end

  describe '#audit_details' do
    it "equals to the destination url" do
      expect(destination.audit_details).to eq(destination.destination_url)
    end
  end
end

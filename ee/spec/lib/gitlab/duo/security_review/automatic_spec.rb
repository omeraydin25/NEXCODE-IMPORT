# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::SecurityReview::Automatic, feature_category: :static_application_security_testing do
  let_it_be(:project) { create(:project, :repository, :in_group) }
  let_it_be(:author) { create(:user, developer_of: project) }

  def create_trigger(reference, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:assign_reviewer]])
    item = if reference
             create(:ai_catalog_item, :with_foundational_flow_reference, foundational_flow_reference: reference)
           else
             create(:ai_catalog_flow, :public)
           end

    consumer = create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item)

    create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: consumer,
      event_types: event_types)
  end

  describe '.trigger_for' do
    it 'returns the assign-reviewer trigger of the Security Review Flow' do
      create_trigger(nil)
      create_trigger('security_review/v1', event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]])
      srf_trigger = create_trigger('security_review/v1')

      expect(described_class.trigger_for(project)).to eq(srf_trigger)
    end

    it 'returns nil when the project has no Security Review Flow trigger' do
      create_trigger(nil)

      expect(described_class.trigger_for(project)).to be_nil
    end
  end

  describe '.replaces_business_logic_scan?' do
    subject(:replaces_scan) { described_class.replaces_business_logic_scan?(project) }

    before do
      allow(described_class).to receive(:available?).with(project).and_return(true)
    end

    it 'is true when Security Review Flow has a trigger' do
      create_trigger('security_review/v1')

      expect(replaces_scan).to be(true)
    end

    it 'is false without a Security Review Flow trigger' do
      expect(replaces_scan).to be(false)
    end

    it 'is false when automatic reviews are not available' do
      create_trigger('security_review/v1')
      allow(described_class).to receive(:available?).with(project).and_return(false)

      expect(replaces_scan).to be(false)
    end
  end

  describe '.applicable?' do
    let(:merge_request) { build(:merge_request, source_project: project, author: author) }
    let!(:business_logic_profile) { attach_scan_profile(:business_logic, post_review_threads: true) }

    def attach_scan_profile(scan_type, configuration_values = nil, name = 'Test Scan Profile')
      create(:security_scan_profile, namespace: project.root_ancestor, scan_type: scan_type, name: name,
        projects: [project]).tap do |profile|
        create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :merge_request_pipeline,
          configuration_values: configuration_values)
      end
    end

    def attach_default_profile(identifier)
      Security::ScanProfileProject.by_project_id(project.id).delete_all
      profile = Security::ScanProfiles::FindOrCreateService
        .execute(namespace: project.root_ancestor, identifier: identifier).payload[:scan_profile]
      create(:security_scan_profile_project, scan_profile: profile, project: project)
    end

    before do
      stub_licensed_features(security_scan_profiles: true)
      stub_application_setting(instance_level_ai_beta_features_enabled: true)
      allow(Ai::Catalog::FoundationalFlows::EnabledFlowsClient).to receive(:enabled?)
        .with('bl_security').and_return(true)
    end

    it { expect(described_class.applicable?(merge_request)).to be(true) }

    it 'is false when the merge request has no author' do
      merge_request.author = nil

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false when Business Logic scan profiles are not enabled for the root group' do
      stub_application_setting(instance_level_ai_beta_features_enabled: false)

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false for a draft' do
      merge_request.title = 'Draft: a merge request'

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false for a merge request from a fork' do
      allow(merge_request).to receive(:for_fork?).and_return(true)

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false for an author who is not a person' do
      merge_request.author = create(:user, :service_account)

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    context 'with a GitLab-provided Business Logic profile' do
      it 'is false for Business Logic (default)' do
        attach_default_profile(:business_logic)

        expect(described_class.applicable?(merge_request)).to be(false)
      end

      it 'is true for Security Review' do
        attach_default_profile(:business_logic_security_review)

        expect(described_class.applicable?(merge_request)).to be(true)
      end
    end

    it 'is false when the Business Logic scan profile does not post review threads' do
      Security::ScanProfileProject.by_project_id(project.id).delete_all
      attach_scan_profile(:business_logic, { post_review_threads: false }, 'No review threads')

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false when the Business Logic scan profile is detached' do
      Security::ScanProfileProject.by_project_id(project.id).delete_all

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false when only another scan type is attached' do
      Security::ScanProfileProject.by_project_id(project.id).delete_all
      attach_scan_profile(:sast)

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false when the Business Logic scan profile has no merge request trigger' do
      Security::ScanProfileTrigger.where(scan_profile: business_logic_profile).delete_all

      expect(described_class.applicable?(merge_request)).to be(false)
    end

    it 'is false when the project is not licensed for scan profiles' do
      stub_licensed_features(security_scan_profiles: false)

      expect(described_class.applicable?(merge_request)).to be(false)
    end
  end

  describe '.post_review_threads?' do
    subject(:post_review_threads) { described_class.post_review_threads?(project) }

    def attach_profile_with(configuration_values)
      profile = create(:security_scan_profile, namespace: project.root_ancestor, scan_type: :business_logic,
        projects: [project])
      create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :merge_request_pipeline,
        configuration_values: configuration_values)
    end

    before do
      stub_licensed_features(security_scan_profiles: true)
    end

    it { is_expected.to be(false) }

    it 'is false for the Business Logic profile with the default configuration' do
      attach_profile_with(nil)

      expect(post_review_threads).to be(false)
    end

    it 'is true when the merge request trigger posts review threads' do
      attach_profile_with(post_review_threads: true)

      expect(post_review_threads).to be(true)
    end

    it 'is cached for the request', :request_store do
      attach_profile_with(post_review_threads: true)
      described_class.post_review_threads?(project)

      expect(project).not_to receive(:security_scan_profile_for)
      expect(post_review_threads).to be(true)
    end
  end

  describe '.permitted?' do
    let(:merge_request) { build_stubbed(:merge_request, source_project: project) }

    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(author, :trigger_ai_flow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(author, :create_duo_workflow_for_ci, project).and_return(true)
    end

    it { expect(described_class.permitted?(merge_request, author)).to be(true) }

    it 'is false and logs when the user cannot create the flow pipeline' do
      allow(Ability).to receive(:allowed?).with(author, :create_duo_workflow_for_ci, project).and_return(false)
      expect(::Gitlab::AppLogger).to receive(:info).with(hash_including(
        message: 'Automatic Duo security review skipped: author cannot run the flow'
      ))

      expect(described_class.permitted?(merge_request, author)).to be(false)
    end
  end
end

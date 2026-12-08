# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::AddInheritedServiceAccountToProjectService, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be_with_refind(:group) { create(:group) }
  let_it_be_with_refind(:project) { create(:project, group: group) }
  let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
  let_it_be(:service_account) { inheritance_consumer.service_account }

  let(:item_consumer) { inheritance_consumer }

  subject(:execute) do
    described_class.new(
      item_consumer: item_consumer, service_account: service_account, project: project, current_user: current_user
    ).execute
  end

  describe '#execute' do
    before do
      stub_stage_checks(project, flows: true)
    end

    it 'adds the service account to the project', :aggregate_failures do
      expect(execute).to be_success

      expect(project.member(service_account)).to have_attributes(
        access_level: Gitlab::Access::DEVELOPER, created_by: current_user
      )
    end

    context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)
      end

      it 'does not add the service account' do
        expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

        expect(execute).to be_success
      end
    end

    context 'when the project settings do not allow the item' do
      before do
        project.project_setting.update!(duo_features_enabled: false)
      end

      it 'does not add the service account', :aggregate_failures do
        expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

        expect(execute).to be_success
        expect(project.member(service_account)).to be_nil
      end
    end

    context 'when the AI Catalog is not available for the project' do
      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :ai_catalog).and_return(false)
      end

      it 'does not add the service account' do
        expect(execute).to be_success
        expect(project.member(service_account)).to be_nil
      end
    end

    context 'when the top-level group turns off custom flows' do
      before do
        group.namespace_settings.update!(duo_custom_flows_enabled: false)
      end

      it 'does not add the service account' do
        expect(execute).to be_success
        expect(project.member(service_account)).to be_nil
      end
    end

    context 'when the item is a third-party flow' do
      let(:item_consumer) do
        create(:ai_catalog_item_consumer, :inheritance, group: group,
          item: create(:ai_catalog_third_party_flow, :public))
      end

      let(:service_account) { item_consumer.service_account }

      context 'when third-party flows are available' do
        before do
          stub_stage_checks(project, flows: true, third_party_flows: true)
        end

        it 'adds the service account' do
          expect(execute).to be_success
          expect(project.member(service_account)).to be_present
        end
      end

      context 'when third-party flows are not available' do
        it 'does not add the service account', :aggregate_failures do
          expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

          expect(execute).to be_success
          expect(project.member(service_account)).to be_nil
        end
      end
    end

    context 'when the item consumer is not an inheritance record' do
      let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, project: project) }

      it 'does not add the service account' do
        expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

        expect(execute).to be_success
      end
    end

    context 'when there is no item consumer' do
      let(:item_consumer) { nil }

      it 'does not add the service account' do
        expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

        expect(execute).to be_success
      end
    end

    context 'when there is no service account' do
      let(:service_account) { nil }

      it 'does not add a service account' do
        expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

        expect(execute).to be_success
      end
    end

    context 'when the service account cannot be added' do
      before do
        allow_next_instance_of(Ai::Catalog::AddServiceAccountToProjectService) do |service|
          allow(service).to receive(:execute)
            .and_return(ServiceResponse.error(message: 'lock failed', reason: :failed_to_obtain_lock))
        end
      end

      it 'logs the failure and returns the error', :aggregate_failures do
        logger = Ai::Catalog::Logger.build
        allow(Ai::Catalog::Logger).to receive(:build).and_return(logger)
        expect(logger).to receive(:error).with(
          message: 'Failed to add service account to project',
          error_message: 'lock failed',
          Labkit::Fields::GL_PROJECT_ID => project.id
        )

        expect(execute).to be_error.and have_attributes(reason: :failed_to_obtain_lock)
      end
    end
  end
end

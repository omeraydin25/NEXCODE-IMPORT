# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Flows::SeedFoundationalFlowsService, feature_category: :ai_catalog_curation do
  let_it_be(:default_organization) { create(:organization, id: Organizations::Organization::DEFAULT_ORGANIZATION_ID) }

  let(:service) { described_class.new }

  describe '#initialize' do
    context 'when the default organization does not exist' do
      before do
        allow(Organizations::Organization).to receive(:default_organization).and_return(nil)
      end

      it 'raises an error' do
        expect { described_class.new }.to raise_error(StandardError, 'Default organization not found')
      end
    end
  end

  describe '#execute' do
    context 'with valid conditions' do
      it 'seeds all foundational flows successfully' do
        result = service.execute

        expect(result).to be_success
        expect(result.message).to eq('Foundational flows seeded successfully')
        expect(Ai::Catalog::Item.foundational_flows.count).to be > 0
      end

      it 'creates items with required attributes' do
        service.execute

        expect(Ai::Catalog::Item.foundational_flows).to all(have_attributes(
          organization_id: default_organization.id,
          item_type: 'flow',
          verification_level: 'gitlab_maintained',
          visibility: 'public',
          project_id: nil,
          foundational_flow_reference: be_present
        ))
      end

      it 'creates released versions for each item' do
        service.execute

        Ai::Catalog::Item.foundational_flows.each do |item|
          expect(item.latest_version).to be_present
          expect(item.latest_version.version).to eq('1.0.0')
          expect(item.latest_version).to be_released
          expect(item.latest_released_version).to eq(item.latest_version)
        end
      end

      it 'creates valid minimal flow definitions' do
        service.execute

        Ai::Catalog::Item.foundational_flows.each do |item|
          definition = item.latest_version.definition

          expect(definition['version']).to eq('v1')
          expect(definition['environment']).to eq('ambient')
          expect(definition['flow']['entry_point']).to eq('foundationalFlow')
          expect(definition['yaml_definition']).to be_present
        end
      end
    end

    context 'when items already exist' do
      it 'does not create duplicates when run multiple times' do
        service.execute
        initial_count = Ai::Catalog::Item.foundational_flows.count

        described_class.new.execute

        expect(Ai::Catalog::Item.foundational_flows.count).to eq(initial_count)
      end

      it 'updates existing items without creating new versions' do
        # Create an existing item
        existing_item = create(:ai_catalog_item,
          foundational_flow_reference: 'code_review/v1',
          name: 'Old Name',
          organization: default_organization
        )

        service.execute

        existing_item.reload
        expect(existing_item.name).to eq('Code Review')
        expect(existing_item.versions.count).to eq(1)
      end

      context 'when an item with the same reference exists in another organization' do
        let_it_be(:other_organization) { create(:organization) }
        let_it_be(:other_item) do
          create(:ai_catalog_item, foundational_flow_reference: 'code_review/v1', organization: other_organization)
        end

        it 'creates an item in the default organization and leaves the other item alone', :aggregate_failures do
          service.execute

          expect(other_item.reload.organization).to eq(other_organization)
          expect(Ai::Catalog::Item.in_organization(default_organization)
            .with_foundational_flow_reference('code_review/v1')).to exist
        end
      end

      it 'reuses an item stored under an aliased reference and leaves its reference unchanged' do
        aliased_item = create(:ai_catalog_item,
          foundational_flow_reference: 'resolve_dependency_bump/experimental',
          organization: default_organization
        )

        expect { service.execute }
          .not_to change { aliased_item.reload.foundational_flow_reference }
          .from('resolve_dependency_bump/experimental')
        expect(Ai::Catalog::Item.with_foundational_flow_reference('resolve_dependency_bump/v1'))
          .to contain_exactly(aliased_item)
      end
    end

    context 'when error handling' do
      context 'when item validation fails' do
        before do
          allow_next_instance_of(Ai::Catalog::Item) do |item|
            allow(item).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
          end
        end

        it 'returns an error response with payload' do
          result = service.execute

          expect(result).to be_error
          expect(result.message).to eq('Failed to seed some foundational flows')
          expect(result.payload).to be_present
        end
      end
    end

    context 'with workflow filtering' do
      it 'seeds all flows' do
        expect { service.execute }
          .to change { Ai::Catalog::Item.foundational_flows.count }
          .by(Ai::Catalog::FoundationalFlow.all.count)
      end
    end

    context 'with display_name usage' do
      it 'uses display_name from workflow definition instead of humanized name' do
        service.execute

        code_review_item = Ai::Catalog::Item.find_by(foundational_flow_reference: 'code_review/v1')

        expect(code_review_item.name).to eq('Code Review')
        expect(code_review_item.name).not_to eq('Code review/v1')
      end
    end

    context 'with workflow attributes mapping' do
      it 'correctly maps all workflow attributes for Code Review flow' do
        service.execute

        code_review_item = Ai::Catalog::Item.find_by(foundational_flow_reference: 'code_review/v1')

        expect(code_review_item).to have_attributes(
          name: 'Code Review',
          description: a_string_starting_with('Streamline code reviews by analyzing code changes'),
          foundational_flow_reference: 'code_review/v1',
          item_type: 'flow',
          verification_level: 'gitlab_maintained',
          visibility: 'public'
        )
      end

      it 'correctly maps all workflow attributes for SAST FP Detection flow' do
        service.execute

        sast_item = Ai::Catalog::Item.find_by(foundational_flow_reference: 'sast_fp_detection/v1')

        expect(sast_item).to have_attributes(
          name: 'SAST False Positive Detection',
          description: 'Analyze critical SAST vulnerabilities.',
          foundational_flow_reference: 'sast_fp_detection/v1',
          item_type: 'flow',
          verification_level: 'gitlab_maintained',
          visibility: 'public'
        )
      end

      it 'correctly maps all workflow attributes for Developer flow' do
        service.execute

        developer_item = Ai::Catalog::Item.find_by(foundational_flow_reference: 'developer/v1')

        expect(developer_item).to have_attributes(
          name: 'Developer',
          description: 'Turn feedback into actionable merge requests or issues.',
          foundational_flow_reference: 'developer/v1',
          item_type: 'flow',
          verification_level: 'gitlab_maintained',
          visibility: 'public'
        )
      end

      it 'seeds all foundational workflows' do
        service.execute

        expect(Ai::Catalog::Item.foundational_flows.count).to eq(Ai::Catalog::FoundationalFlow.all.count)
      end

      it 'ensures all seeded items have descriptions' do
        service.execute

        Ai::Catalog::Item.foundational_flows.each do |item|
          expect(item.description).to be_present
          expect(item.description).not_to include('/v1')
        end
      end
    end
  end
end

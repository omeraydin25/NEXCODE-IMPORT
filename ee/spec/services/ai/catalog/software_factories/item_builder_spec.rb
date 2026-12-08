# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::SoftwareFactories::ItemBuilder, :aggregate_failures, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, name: 'Delivery') }
  let_it_be(:user) { create(:user) }

  let(:content) { "schema: 2\nname: Delivery factory\ndescription: Ships it\nvisibility: restricted\n" }
  let(:item) { nil }

  subject(:built) do
    described_class.new(item: item, project: project, current_user: user, configuration: configuration(content)).build
  end

  def configuration(content)
    parsed = Gitlab::Ai::DapFactory::ProjectConfiguration::Parsers.parse(content).configuration
    Gitlab::Ai::DapFactory::ProjectConfiguration::DefinitionChecker.new(parsed).check.configuration
  end

  def stored(content)
    Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Parser.dump(configuration(content))
  end

  describe '#build' do
    context 'without an item' do
      it 'builds an item with the values from the file and a released 1.0.0 version, without saving it' do
        expect(built).to be_new_record
        expect(built).to be_valid
        expect(built).to have_attributes(
          item_type: 'software_factory', name: 'Delivery factory', description: 'Ships it', visibility: 'restricted',
          project: project, organization: project.organization
        )
        expect(built.latest_version).to have_attributes(
          version: '1.0.0', schema_version: 1, definition: stored(content), created_by: user
        )
        expect(built.latest_version.definition).to include(
          'system' => { 'definition_version' => Gitlab::Ai::DapFactory::Definition.current.version },
          'yaml_definition' => content
        )
        expect(built.latest_version.release_date).to be_present
      end

      it 'stores every stage with its settings' do
        content = "schema: 2\nname: D\nstatus: { build: B, review: R }\n" \
          "stages:\n  build: { enabled: true, checkpoint: true, flow: developer/v1 }\n  " \
          "review: { enabled: true, reviewer: '@bob', max_fix_runs: 5 }\n"

        version = described_class.new(item: nil, project: project, current_user: user,
          configuration: configuration(content)).build.latest_version

        expect(version).to be_valid
        expect(version.definition['stages']).to include(
          'build' => { 'enabled' => true, 'manual' => false, 'checkpoint' => true,
                       'mark_merge_requests_ready' => false, 'flow' => 'developer/v1' },
          'review' => { 'enabled' => true, 'manual' => false, 'checkpoint' => true,
                        'mark_merge_requests_ready' => false, 'reviewer' => 'bob', 'max_fix_runs' => 5 }
        )
      end

      context 'when the file sets only a name' do
        let(:content) { "schema: 2\nname: Delivery factory\n" }

        it 'uses the default description and private visibility' do
          expect(built).to be_valid
          expect(built).to have_attributes(description: 'Software Factory for Delivery', visibility: 'private')
        end
      end

      context 'when the visibility is not one a factory can have' do
        using RSpec::Parameterized::TableSyntax

        where(:visibility) { %w[public everyone] }

        with_them do
          let(:content) { "schema: 2\nname: Delivery factory\nvisibility: #{visibility}\n" }

          it 'reports it instead of raising' do
            expect(built).not_to be_valid
            expect(built.errors.attribute_names).to contain_exactly(:visibility)
          end
        end
      end
    end

    context 'with an item' do
      let_it_be(:old_content) { "schema: 2\nname: Old name\ndescription: Old\n" }
      let_it_be_with_reload(:owner_item) do
        create(:ai_catalog_software_factory, :private, project: project, name: 'Old name', description: 'Old',
          versions: build_list(:ai_catalog_software_factory_version, 1, :released, item: nil, version: '1.0.0',
            definition: { 'schema' => 2, 'name' => 'Old name', 'description' => 'Old', 'stages' => {},
                          'system' => { 'definition_version' => 1 }, 'yaml_definition' => old_content }))
      end

      let(:item) { owner_item }

      it 'builds the next minor version and takes the values from the file' do
        expect(built).to eq(owner_item)
        expect(built).to be_valid
        expect(built).to have_attributes(name: 'Delivery factory', description: 'Ships it', visibility: 'restricted')
        expect(built.latest_version).to be_new_record
        expect(built.latest_version).to have_attributes(version: '1.1.0', definition: stored(content))
      end

      context 'when the new file drops the description or leaves it blank' do
        using RSpec::Parameterized::TableSyntax

        where(:content) { ["schema: 2\nname: Old name\n", "schema: 2\nname: Old name\ndescription: '  '\n"] }

        with_them do
          it 'uses the default description again' do
            expect(built).to be_valid
            expect(built.description).to eq('Software Factory for Delivery')
          end
        end
      end

      context 'when the content is the same' do
        let(:content) { old_content }

        it 'changes nothing' do
          expect(built).not_to be_changed
          expect(built.latest_version).to be_persisted
        end
      end
    end
  end
end

# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::Definition, :aggregate_failures, feature_category: :dap_triggers do
  let(:path) { File.join(described_class::DIRECTORY, 'v1.yml') }
  let(:data) { YAML.safe_load_file(path) }

  def load_definition(data)
    described_class.new(data)
  end

  it 'loads every definition file, so a mistake in one fails here and not when a trigger fires' do
    expect(described_class.all.map(&:version)).to include(1)
  end

  it 'uses the highest version as the current definition' do
    expect(described_class.current.version).to eq(described_class.all.map(&:version).max)
  end

  context 'when a file name does not match its version' do
    let(:directory) { Dir.mktmpdir }

    before do
      File.write(File.join(directory, 'v2.yml'), File.read(path))
      stub_const("#{described_class}::DIRECTORY", directory)
      described_class.reset!
    end

    after do
      described_class.reset!
      FileUtils.rm_rf(directory)
    end

    it 'rejects the file' do
      expect { described_class.all }
        .to raise_error(described_class::InvalidError, /v2.yml: version 1 must match the file name/)
    end
  end

  describe 'version 1' do
    subject(:definition) { load_definition(data) }

    it 'has the seven triggers of ADR 005' do
      expect(definition.triggers.map(&:key))
        .to eq(%w[triage approved_plan plan build review_loop merge_conflict relay])
    end

    it 'gives each Stage with a flow its default flow' do
      expect(definition.stage_flows).to eq(
        'triage' => 'triage', 'plan' => 'generate_workplan', 'build' => 'developer', 'review' => 'developer'
      )
      expect(definition.flow_stage?('verify')).to be(false)
      expect(definition.flow_stage?('ship')).to be(false)
    end

    it 'gives the default flow of a Stage, and none for a Stage with no flow' do
      expect(definition.default_flow_for('build')).to eq(definition.flow('developer'))
      expect(definition.default_flow_for('verify')).to be_nil
      expect(definition.default_flow_for('ship')).to be_nil
    end

    it 'moves Build on to the next Stage, and Plan back to Triage' do
      triggers = definition.triggers.index_by(&:key)

      expect(triggers['build'].on_finish).to have_attributes(next_stage?: true,
        merge_requests_ready: '$[[ stages.build.mark_merge_requests_ready ]]')
      expect(triggers['plan'].on_finish).to have_attributes(next_stage?: false, stage: 'triage')
      expect(triggers['triage'].on_finish).to be_nil
    end

    it 'creates the approved plan trigger only if its Status is set' do
      approved_plan = definition.triggers.find { |trigger| trigger.key == 'approved_plan' }

      expect(approved_plan.only_if).to eq('$[[ status.plan_approved ]]')
    end

    it 'refers to Triage and Relay by foundational reference, and by AI Catalog flow until then' do
      expect(definition.flow('triage')).to have_attributes(foundational: 'triage/v1',
        catalog_project: 'gitlab-org/gitlab', catalog_name: 'Software Factory Triage')
      expect(definition.flow('relay')).to have_attributes(foundational: 'relay/v1',
        catalog_project: 'gitlab-org/gitlab', catalog_name: 'Software Factory Relay')
    end

    it 'sends work from Plan back to Triage' do
      expect(definition.targets.map { |trigger, stage| [trigger.key, stage] }).to eq([%w[plan triage]])
    end

    it 'names the Stage that relay needs' do
      relay = definition.triggers.find { |trigger| trigger.key == 'relay' }

      expect(relay).to have_attributes(stage: nil, requires_stage: 'build', needed_stage: 'build')
    end

    it 'cannot be changed through a trigger' do
      trigger = definition.triggers.first

      expect(trigger.description).to be_frozen
      expect(trigger.event_types).to be_frozen
      expect(trigger.filter).to be_frozen
      expect(trigger.filter.dig('work_item', 'rules', 0)).to be_frozen
      expect(trigger.filter.dig('work_item', 'rules', 0, 'value', 0)).to be_frozen
      expect(definition.requires['flows_enabled']).to be_frozen
      expect(definition.entry_work_item_types).to be_frozen
    end

    it 'leaves the data it loads from unfrozen' do
      definition

      expect(data['entry_work_item_types']).not_to be_frozen
    end
  end

  describe 'validation when it loads' do
    def changed
      yield data

      data
    end

    def rules(trigger)
      data['triggers'][trigger]['filter'].each_value.first['rules']
    end

    shared_examples 'an invalid definition' do |message|
      it 'fails to load' do
        expect { load_definition(data) }.to raise_error(described_class::InvalidError, message)
      end
    end

    it 'rejects an unknown placeholder' do
      rules('plan')[1]['value'] = ['$[[ status.nope ]]']

      expect { load_definition(data) }.to raise_error(described_class::InvalidError, /status.nope is not a placeholder/)
    end

    it 'rejects a placeholder inside other text' do
      expect { load_definition(changed { |d| d['triggers']['plan']['description'] = 'Plan for $[[ status.plan ]]' }) }
        .to raise_error(described_class::InvalidError, /a placeholder must be the whole value/)
    end

    describe 'a placeholder in the wrong place' do
      context 'when it is a whole description' do
        before do
          data['triggers']['plan']['description'] = '$[[ status.plan ]]'
        end

        it_behaves_like 'an invalid definition', /triggers.plan.description: status.plan cannot be used here/
      end

      context 'when it is a flow in a filter rule value' do
        before do
          rules('plan')[1]['value'] = ['$[[ stages.build.flow ]]']
        end

        it_behaves_like 'an invalid definition', /stages.build.flow cannot be used here/
      end

      context 'when it is a filter rule field' do
        before do
          rules('plan')[1]['field'] = '$[[ status.plan ]]'
        end

        it_behaves_like 'an invalid definition', /rules.field: status.plan cannot be used here/
      end

      context 'when it is a status in a work item type rule' do
        before do
          rules('plan')[2]['value'] = ['$[[ status.plan ]]']
        end

        it_behaves_like 'an invalid definition', /rules.value: status.plan cannot be used here/
      end

      context 'when it is the work item types in a status rule' do
        before do
          rules('plan')[1]['value'] = ['$[[ entry_work_item_type_ids ]]']
        end

        it_behaves_like 'an invalid definition', /rules.value: entry_work_item_type_ids cannot be used here/
      end

      context 'when it is a status in a merge request rule' do
        before do
          rules('review_loop')[0]['value'] = ['$[[ status.review ]]']
        end

        it_behaves_like 'an invalid definition', /rules.value: status.review cannot be used here/
      end

      context 'when it is the merge request setting of a Stage with no flow' do
        before do
          data['triggers']['build'].merge!('stage' => 'verify', 'flow' => 'developer')
          data['triggers']['build']['on_finish']['merge_requests_ready'] =
            '$[[ stages.verify.mark_merge_requests_ready ]]'
        end

        it_behaves_like 'an invalid definition', /merge_requests_ready must be true, false or/
      end

      context 'when it is a filter value outside a rule' do
        before do
          data['triggers']['plan']['filter']['work_item']['value'] = '$[[ status.plan ]]'
        end

        it_behaves_like 'an invalid definition', /filter.work_item.value: status.plan cannot be used here/
      end

      context 'when it is in a filter with no rules' do
        before do
          data['triggers']['plan']['filter']['work_item'] = { 'value' => '$[[ status.plan ]]' }
        end

        it_behaves_like 'an invalid definition', /filter.work_item.value: status.plan cannot be used here/
      end

      context 'when it is a rule that is not a mapping' do
        before do
          rules('plan')[1] = '$[[ status.plan ]]'
        end

        it_behaves_like 'an invalid definition', /work_item.rules: status.plan cannot be used here/
      end

      context 'when it is a key' do
        before do
          data['flows']['$[[ status.plan ]]'] = data['flows']['relay']
        end

        it_behaves_like 'an invalid definition', /flows: status.plan cannot be used here/
      end

      context 'when it is a trigger key' do
        before do
          data['triggers']['$[[ status.plan ]]'] = data['triggers']['plan']
        end

        it_behaves_like 'an invalid definition', /triggers: status.plan cannot be used here/
      end

      context 'when it is the Stage flow on a trigger with no Stage' do
        before do
          data['triggers']['relay']['flow'] = '$[[ stages.build.flow ]]'
        end

        it_behaves_like 'an invalid definition', /triggers.relay.flow must be a flow of the definition/
      end

      context 'when it is outside the triggers' do
        before do
          data['entry_work_item_types'] = ['$[[ entry_work_item_type_ids ]]']
        end

        it_behaves_like 'an invalid definition', /entry_work_item_types: entry_work_item_type_ids cannot be used here/
      end

      context 'when it is unknown and outside the triggers' do
        before do
          data['flows']['triage']['catalog']['name'] = '$[[ nope ]]'
        end

        it_behaves_like 'an invalid definition', /flows.triage.catalog.name: nope is not a placeholder/
      end

      context 'when only_if is not a status' do
        before do
          data['triggers']['approved_plan']['only_if'] = '$[[ entry_work_item_type_ids ]]'
        end

        it_behaves_like 'an invalid definition', /only_if must be a \$\[\[ status.<key> \]\] placeholder/
      end

      context 'when only_if is not a placeholder' do
        before do
          data['triggers']['approved_plan']['only_if'] = true
        end

        it_behaves_like 'an invalid definition', /only_if must be a \$\[\[ status.<key> \]\] placeholder/
      end

      context 'when merge_requests_ready is not a Stage setting' do
        before do
          data['triggers']['build']['on_finish']['merge_requests_ready'] = '$[[ status.build ]]'
        end

        it_behaves_like 'an invalid definition', /merge_requests_ready must be true, false or/
      end

      context "when merge_requests_ready is another Stage's setting" do
        before do
          data['triggers']['build']['on_finish']['merge_requests_ready'] =
            '$[[ stages.review.mark_merge_requests_ready ]]'
        end

        it_behaves_like 'an invalid definition', /merge_requests_ready must be true, false or/
      end
    end

    it 'rejects a merge_requests_ready that is not true, false or a placeholder' do
      expect { load_definition(changed { |d| d['triggers']['build']['on_finish']['merge_requests_ready'] = 'yes' }) }
        .to raise_error(described_class::InvalidError, /merge_requests_ready must be true, false or/)
    end

    it 'rejects a definition that is not a mapping' do
      expect { load_definition([]) }.to raise_error(described_class::InvalidError, /must be a mapping/)
    end

    it 'rejects a Stage default for a Stage that does not exist' do
      expect { load_definition(changed { |d| d['stages']['deploy'] = { 'flow' => 'developer' } }) }
        .to raise_error(described_class::InvalidError, /stages.deploy is not a Stage/)
    end

    it 'rejects a Stage default that is not a flow of the definition' do
      expect { load_definition(changed { |d| d['stages']['build']['flow'] = 'deploy' }) }
        .to raise_error(described_class::InvalidError, /stages.build.flow is not a flow of the definition/)
    end

    it 'rejects a description that is not text' do
      expect { load_definition(changed { |d| d['triggers']['plan']['description'] = 1 }) }
        .to raise_error(described_class::InvalidError, /triggers.plan.description must be text/)
    end

    it 'rejects a list that is not a list of text' do
      expect { load_definition(changed { |d| d['entry_work_item_types'] = 'Issue' }) }
        .to raise_error(described_class::InvalidError, /entry_work_item_types must be a list of text/)
    end

    it 'rejects a filter that is not a mapping' do
      expect { load_definition(changed { |d| d['triggers']['plan']['filter'] = [] }) }
        .to raise_error(described_class::InvalidError, /triggers.plan.filter must be a mapping/)
    end

    it 'rejects a minimum version above the version' do
      expect { load_definition(changed { |d| d['minimum_version'] = 2 }) }
        .to raise_error(described_class::InvalidError, /minimum_version cannot be above version/)
    end

    it 'rejects a version that is not a positive integer' do
      expect { load_definition(changed { |d| d['version'] = '1' }) }
        .to raise_error(described_class::InvalidError, /version must be a positive integer/)
    end

    it 'rejects an unknown key' do
      expect { load_definition(changed { |d| d['triggers']['plan']['when'] = {} }) }
        .to raise_error(described_class::InvalidError, /triggers.plan.when is not a known key/)
    end

    it 'rejects a trigger with both a stage and requires_stage' do
      expect { load_definition(changed { |d| d['triggers']['relay']['stage'] = 'build' }) }
        .to raise_error(described_class::InvalidError, /needs exactly one of stage and requires_stage/)
    end

    it 'rejects a trigger of no Stage' do
      expect { load_definition(changed { |d| d['triggers']['relay'].delete('requires_stage') }) }
        .to raise_error(described_class::InvalidError, /needs exactly one of stage and requires_stage/)
    end

    it 'rejects a Stage that does not exist' do
      expect { load_definition(changed { |d| d['triggers']['plan']['stage'] = 'deploy' }) }
        .to raise_error(described_class::InvalidError, /deploy is not a Stage/)
    end

    it 'rejects an unknown event type' do
      expect { load_definition(changed { |d| d['triggers']['plan']['event_types'] = ['issue'] }) }
        .to raise_error(described_class::InvalidError, /issue is not an event type/)
    end

    it 'rejects a filter for an event type the trigger does not use' do
      expect { load_definition(changed { |d| d['triggers']['plan']['filter']['merge_request'] = { 'rules' => [] } }) }
        .to raise_error(described_class::InvalidError, /filter.merge_request is not one of its event types/)
    end

    it 'rejects a flow that the definition does not define' do
      expect { load_definition(changed { |d| d['triggers']['relay']['flow'] = 'deploy' }) }
        .to raise_error(described_class::InvalidError, /triggers.relay.flow must be a flow of the definition/)
    end

    it 'rejects the flow of another Stage' do
      expect { load_definition(changed { |d| d['triggers']['plan']['flow'] = '$[[ stages.build.flow ]]' }) }
        .to raise_error(described_class::InvalidError, /triggers.plan.flow must be a flow of the definition/)
    end

    describe 'a flow reference' do
      context 'when foundational is not a foundational flow reference' do
        before do
          data['flows']['triage']['foundational'] = 'Triage'
        end

        it_behaves_like 'an invalid definition', /flows.triage.foundational is not a foundational flow reference/
      end

      context 'when the catalog flow has no name' do
        before do
          data['flows']['relay']['catalog'] = { 'project' => 'gitlab-org/gitlab' }
        end

        it_behaves_like 'an invalid definition', /flows.relay.catalog needs project and name/
      end

      context 'when the catalog flow has a name that is not text' do
        before do
          data['flows']['relay']['catalog']['name'] = 1
        end

        it_behaves_like 'an invalid definition', /flows.relay.catalog needs project and name/
      end

      context 'when it has neither foundational nor catalog' do
        before do
          data['flows']['triage'] = {}
        end

        it_behaves_like 'an invalid definition', /flows.triage needs foundational or catalog/
      end
    end

    it 'rejects an on_finish target that is neither next nor a Stage' do
      expect { load_definition(changed { |d| d['triggers']['plan']['on_finish'] = { 'stage' => 'done' } }) }
        .to raise_error(described_class::InvalidError, /must be next/)
    end

    it 'rejects a named target other than the temporary return from Plan to Triage' do
      data['triggers']['build']['on_finish'] = { 'stage' => 'review' }

      expect { load_definition(data) }.to raise_error(described_class::InvalidError, /must be next/)
    end

    it 'rejects a return to Triage from a Stage other than Plan' do
      data['triggers']['build']['on_finish'] = { 'stage' => 'triage' }

      expect { load_definition(data) }.to raise_error(described_class::InvalidError, /must be next/)
    end

    it 'rejects on_finish on a trigger with no Stage' do
      data['triggers']['relay'].merge!('event_types' => ['work_item'], 'filter' => {},
        'on_finish' => { 'stage' => 'next' })

      expect { load_definition(data) }.to raise_error(described_class::InvalidError, /needs a trigger of a Stage/)
    end

    it 'rejects on_finish on a trigger that does not start on a work item' do
      expect { load_definition(changed { |d| d['triggers']['review_loop']['on_finish'] = { 'stage' => 'next' } }) }
        .to raise_error(described_class::InvalidError, /needs the work_item event type/)
    end

    it 'rejects a required flow that the definition does not define' do
      expect { load_definition(changed { |d| d['requires']['flows_enabled'] << 'deploy' }) }
        .to raise_error(described_class::InvalidError, /requires.flows_enabled: deploy is not a flow/)
    end

    it 'rejects a project setting that setup cannot check' do
      expect { load_definition(changed { |d| d['requires']['project_settings'] << 'feature_flag' }) }
        .to raise_error(described_class::InvalidError, /feature_flag is not supported/)
    end
  end
end

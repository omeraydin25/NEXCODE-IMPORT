# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::ProjectConfiguration::ProjectChecker, :aggregate_failures,
  feature_category: :dap_triggers do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:root) { project.root_ancestor }
  let_it_be(:organization) { project.organization }
  let_it_be(:flow) { create(:ai_catalog_item, :flow, :public, organization: organization) }

  before_all do
    create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: flow)

    ['In dev', 'In review', 'Approved'].each do |name|
      create(:work_item_custom_status, namespace: root, name: name)
    end
  end

  def check(yaml)
    configuration = Gitlab::Ai::DapFactory::ProjectConfiguration::Parsers.parse("schema: 2\nname: D\n#{yaml}")
      .configuration

    described_class.new(configuration, project).check
  end

  def build_with_flow(value)
    check("status: { build: In dev }\nstages: { build: { enabled: true, flow: '#{value}' } }\n")
  end

  context 'with statuses and flows the project has' do
    let(:yaml) do
      <<~YAML
        status: { build: In dev, review: In review, plan_approved: Approved }
        stages:
          build: { enabled: true, flow: #{flow.id} }
          review: { enabled: true, flow: developer/v1 }
      YAML
    end

    it 'returns the configuration' do
      result = check(yaml)

      expect(result).to be_valid
      expect(result.warnings).to be_empty
      expect(result.configuration.stage('build').flow).to eq(flow.id)
    end
  end

  describe 'statuses' do
    where(:yaml, :path, :status, :match) do
      "status: { build: Shipped }\nstages: { build: { enabled: true, manual: true } }\n" | 'status.build' |
        'Shipped' | nil
      "status: { build: in dev }\nstages: { build: { enabled: true, manual: true } }\n" | 'status.build' |
        'in dev' | 'In dev'
      "status: { plan_approved: Shipped }\n" | 'status.plan_approved' | 'Shipped' | nil
    end

    with_them do
      let(:message) do
        if match
          format(s_('DapSoftwareFactory|"%{status}" is not a work item status in this project. ' \
            'Did you mean "%{match}"?'), status: status, match: match)
        else
          format(s_('DapSoftwareFactory|"%{status}" is not a work item status in this project.'), status: status)
        end
      end

      it 'reports the unknown status' do
        result = check(yaml)

        expect(result.configuration).to be_nil
        expect(result.errors).to contain_exactly(have_attributes(path: path, code: :unknown_status, message: message))
      end
    end

    it 'does not check the status of a disabled stage' do
      expect(check("status: { build: Shipped }\n")).to be_valid
    end
  end

  describe 'a custom flow the project has not enabled' do
    shared_examples 'a flow that is not enabled' do
      it 'gives one answer, whether the item exists or not' do
        result = build_with_flow(item_id)

        expect(result.errors).to contain_exactly(have_attributes(path: 'stages.build.flow', code: :flow_not_enabled,
          message: format(s_('DapSoftwareFactory|%{flow} is a flow that has not been turned on in this project. ' \
            'Flows that are on based on group inheritance cannot be used in a stage.'), flow: item_id)))
      end
    end

    context 'with a public flow the project has not enabled' do
      let(:item_id) { create(:ai_catalog_item, :flow, :public, organization: organization).id }

      it_behaves_like 'a flow that is not enabled'
    end

    context 'with a flow the project has, but disabled' do
      let(:item_id) do
        item = create(:ai_catalog_item, :flow, :public, organization: organization)
        create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item, enabled: false)
        item.id
      end

      it_behaves_like 'a flow that is not enabled'
    end

    context 'with a flow the group enabled through inheritance' do
      let(:item_id) do
        item = create(:ai_catalog_item, :flow, :public, organization: organization)
        create(:ai_catalog_item_consumer, :inheritance, group: root, item: item)
        item.id
      end

      it_behaves_like 'a flow that is not enabled'
    end

    context 'with a private item of another project that is not a flow' do
      let(:item_id) { create(:ai_catalog_item, :agent, :private, project: create(:project, :in_group)).id }

      it_behaves_like 'a flow that is not enabled'
    end

    context 'with a deleted flow' do
      let(:item_id) { create(:ai_catalog_item, :flow, :public, :soft_deleted, organization: organization).id }

      it_behaves_like 'a flow that is not enabled'
    end

    context 'with an ID that does not exist' do
      let(:item_id) { non_existing_record_id }

      it_behaves_like 'a flow that is not enabled'
    end

    context 'when ai_catalog_group_inherited_consumers is disabled' do
      before do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)
      end

      it 'asks to turn the flow on in the AI Catalog' do
        result = build_with_flow(non_existing_record_id)

        expect(result.errors).to contain_exactly(have_attributes(code: :flow_not_enabled,
          message: format(s_('DapSoftwareFactory|%{flow} has not been turned on for this project. To use this ' \
            'flow, turn it on in the AI Catalog first.'), flow: non_existing_record_id)))
      end
    end
  end

  it 'accepts an enabled third-party flow' do
    item = create(:ai_catalog_item, :third_party_flow, :public, organization: organization)
    create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item)

    expect(build_with_flow(item.id)).to be_valid
  end

  it 'rejects an enabled item that is not a flow' do
    agent = create(:ai_catalog_item_consumer, project: project)

    expect(build_with_flow(agent.ai_catalog_item_id).errors)
      .to contain_exactly(have_attributes(path: 'stages.build.flow', code: :not_a_flow))
  end

  describe 'foundational flows' do
    where(:reference, :codes) do
      'developer/v1'                         | []
      'resolve_dependency_bump/experimental' | []
      'nope/v1'                              | [:unknown_foundational_flow]
    end

    with_them do
      before do
        [Ai::Catalog::FoundationalFlow.developer_v1, Ai::Catalog::FoundationalFlow.resolve_dependency_bump_v1]
          .each { |flow| allow(flow).to receive(:available_for?).with(root).and_return(true) }
      end

      it 'needs the flow to exist' do
        expect(build_with_flow(reference).errors.map(&:code)).to eq(codes)
      end
    end
  end

  it 'rejects a foundational flow that is not available for the top-level group' do
    allow(Ai::Catalog::FoundationalFlow.developer_v1).to receive(:available_for?).with(root).and_return(false)

    expect(build_with_flow('developer/v1').errors).to contain_exactly(
      have_attributes(path: 'stages.build.flow', code: :foundational_flow_unavailable,
        message: 'developer/v1 is not available for this project, so Build cannot run it. Use another flow.')
    )
  end

  it 'does not check the flow of a disabled stage' do
    expect(check("stages: { build: { enabled: false, flow: nope/v1 } }\n")).to be_valid
  end

  it 'looks up the items and consumers once for stages that share a flow' do
    build_with_flow(flow.id)
    one = ActiveRecord::QueryRecorder.new { build_with_flow(flow.id) }
    shared = ActiveRecord::QueryRecorder.new do
      check("status: { plan: In dev, build: In review }\n" \
        "stages: { plan: { enabled: true, flow: #{flow.id} }, build: { enabled: true, flow: #{flow.id} } }\n")
    end

    expect(shared.count).to eq(one.count)
  end

  describe 'fix_loop_not_applied' do
    def review_with_flow(value)
      check("status: { review: In review }\nstages: { review: { enabled: true, flow: '#{value}' } }\n")
    end

    it 'warns when Review runs a foundational flow that is not Developer' do
      expect(review_with_flow('fix_pipeline/v1').warnings)
        .to contain_exactly(have_attributes(path: 'stages.review.flow', code: :fix_loop_not_applied))
    end

    it 'warns when Review runs a custom flow' do
      expect(review_with_flow(flow.id).warnings)
        .to contain_exactly(have_attributes(path: 'stages.review.flow', code: :fix_loop_not_applied))
    end

    it 'does not warn for Developer' do
      expect(review_with_flow('developer/v1').warnings).to be_empty
    end
  end

  describe 'chaining_off' do
    let(:yaml) do
      "status: { build: In dev, review: In review }\nstages: { build: { enabled: true }, review: { enabled: true } }\n"
    end

    it 'warns for each stage that moves work on, and for Review' do
      stub_feature_flags(ai_flow_trigger_chaining: false)

      expect(check(yaml).warnings).to contain_exactly(
        have_attributes(path: 'stages.build', code: :chaining_off),
        have_attributes(path: 'stages.review', code: :chaining_off))
    end

    it 'does not warn for a stage with a checkpoint, or for Review when it runs no flow' do
      stub_feature_flags(ai_flow_trigger_chaining: false)

      expect(check("status: { build: In dev }\nstages: { build: { enabled: true, checkpoint: true } }\n").warnings)
        .to be_empty
    end

    it 'does not warn when chaining is on' do
      expect(check(yaml).warnings).to be_empty
    end
  end
end

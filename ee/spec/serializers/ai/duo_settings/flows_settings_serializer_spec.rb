# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoSettings::FlowsSettingsSerializer, feature_category: :duo_agent_platform do
  include I18nHelper

  let(:namespace_settings) { build(:namespace_settings) }
  let(:ai_settings) { build(:namespace_ai_settings) }
  let(:group) { build(:group, namespace_settings: namespace_settings, ai_settings: ai_settings, id: 7) }
  let(:current_user) { build(:user) }

  let(:flow_definitions) do
    [
      {
        foundational_flow_reference: 'test_flow/v1',
        display_name: s_('FoundationalFlow|Test Flow'),
        description: s_('FoundationalFlow|Test Description'),
        feature_maturity: 'ga'
      },
      {
        foundational_flow_reference: 'beta_flow/v1',
        display_name: s_('FoundationalFlow|Beta Flow'),
        description: s_('FoundationalFlow|Beta Flow Description'),
        feature_maturity: 'beta'
      }
    ]
  end

  let(:serializer) do
    described_class.new(
      group, current_user: current_user, flows: ::Ai::DuoSettings::FoundationalFlowsPresenter.new(group)
    )
  end

  subject(:settings) { serializer.settings }

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
    stub_licensed_features(ai_features: true)
    allow(::Ai::Catalog::FoundationalFlow).to receive(:fixed_items).and_return(flow_definitions)
    allow(group.root_ancestor).to receive(:has_active_add_on_purchase?).with([:duo_enterprise]).and_return(false)
    allow(group.root_ancestor).to receive(:consented_to?).with(:code_review_flow_dap_routing).and_return(false)
    clear_foundational_flow_cache
  end

  after do
    clear_foundational_flow_cache
  end

  # The catalog memoizes its fixed items, so the stubbed definitions must not leak between examples.
  def clear_foundational_flow_cache
    ::Ai::Catalog::FoundationalFlow.send(:storage).clear
    return unless ::Ai::Catalog::FoundationalFlow.instance_variable_defined?(:@raw_items)

    ::Ai::Catalog::FoundationalFlow.remove_instance_variable(:@raw_items)
  end

  def listed_flows
    Gitlab::Json.safe_parse(settings[:available_foundational_flows])
  end

  it 'returns the settings of a top-level group as data attribute values' do
    expect(settings.except(:available_foundational_flows)).to eq({
      duo_enterprise_active: 'false',
      code_review_flow_consent_given: 'false',
      duo_remote_flows_availability: namespace_settings.duo_remote_flows_availability.to_s,
      duo_foundational_flows_availability: namespace_settings.duo_foundational_flows_availability.to_s,
      duo_scheduled_triggers_availability: namespace_settings.duo_scheduled_triggers_availability.to_s,
      duo_custom_agents_availability: namespace_settings.duo_custom_agents_availability.to_s,
      duo_custom_flows_availability: namespace_settings.duo_custom_flows_availability.to_s,
      duo_external_agents_availability: namespace_settings.duo_external_agents_availability.to_s,
      tool_approval_for_session_availability: namespace_settings.tool_approval_for_session_availability.to_s,
      duo_auto_mode_availability: namespace_settings.duo_auto_mode_availability.to_s,
      selected_foundational_flow_references: '[]',
      group_is_root: 'true',
      duo_template_project: nil
    })
  end

  it 'lists the GA flows with their descriptions rendered' do
    expect(listed_flows).to contain_exactly(
      a_hash_including('name' => 'Test Flow', 'description' => 'Test Description', 'reference' => 'test_flow/v1')
    )
    expect(listed_flows.first['descriptionHtml']).to eq('Test Description')
  end

  it 'omits the auto mode availability while its feature flag is off' do
    stub_feature_flags(duo_auto_mode: false)

    expect(serializer.duo_auto_mode_enabled?).to be(false)
    expect(settings).not_to have_key(:duo_auto_mode_availability)
  end

  it 'reports the top-level group Duo Enterprise add-on and Code Review consent' do
    allow(group.root_ancestor).to receive(:has_active_add_on_purchase?).with([:duo_enterprise]).and_return(true)
    allow(group.root_ancestor).to receive(:consented_to?).with(:code_review_flow_dap_routing).and_return(true)

    expect(settings).to include(duo_enterprise_active: 'true', code_review_flow_consent_given: 'true')
  end

  it 'translates the flow names and descriptions' do
    translations = {
      'FoundationalFlow|Test Flow' => 'Test Flow in German',
      'FoundationalFlow|Test Description' => 'Test Description in German'
    }

    with_stubbed_translations(:de, translations) do
      expect(listed_flows).to contain_exactly(
        a_hash_including('name' => 'Test Flow in German', 'description' => 'Test Description in German')
      )
      expect(listed_flows.first['descriptionHtml']).to eq('Test Description in German')
    end
  end

  it 'lists the beta flows too when the group turned on experiment features' do
    namespace_settings.experiment_features_enabled = true

    expect(listed_flows.pluck('reference')).to contain_exactly('test_flow/v1', 'beta_flow/v1')
  end

  it 'marks only the flows that appeared after the group last saved as new' do
    namespace_settings.experiment_features_enabled = true
    ai_settings.seen_foundational_flow_references = %w[test_flow/v1]

    expect(listed_flows.to_h { |flow| [flow['reference'], flow['isNew']] })
      .to eq('test_flow/v1' => false, 'beta_flow/v1' => true)
  end

  context 'when a flow description contains a Markdown link' do
    let(:flow_definitions) do
      [
        {
          foundational_flow_reference: 'linked_flow/v1',
          display_name: 'Linked Flow',
          description: 'See [the docs](https://example.com) first.',
          feature_maturity: 'ga'
        }
      ]
    end

    it 'renders the description inline without a paragraph' do
      description_html = listed_flows.first['descriptionHtml']

      expect(description_html).to start_with('See <a ')
      expect(description_html).to include('href="https://example.com"', '>the docs</a> first.')
      expect(description_html).not_to include('<p')
    end
  end

  context 'with an Ultimate-only flow' do
    let(:flow_definitions) do
      super() << {
        foundational_flow_reference: 'ultimate_flow/v1',
        display_name: s_('FoundationalFlow|Ultimate Flow'),
        description: s_('FoundationalFlow|Ultimate Flow Description'),
        feature_maturity: 'ga',
        ultimate_only: true
      }
    end

    it 'lists it with the ai_features license' do
      expect(listed_flows.pluck('reference')).to contain_exactly('test_flow/v1', 'ultimate_flow/v1')
    end

    it 'leaves it out without the license' do
      stub_licensed_features(ai_features: false)

      expect(listed_flows.pluck('reference')).to contain_exactly('test_flow/v1')
    end
  end

  context 'when the group is off GitLab.com' do
    before do
      stub_saas_features(gitlab_com_subscriptions: false)
    end

    it 'lists only the GA flows' do
      expect(listed_flows.pluck('reference')).to contain_exactly('test_flow/v1')
    end

    it 'lists the beta flows too when the instance turned on beta features' do
      stub_application_setting(instance_level_ai_beta_features_enabled: true)

      expect(listed_flows.pluck('reference')).to contain_exactly('test_flow/v1', 'beta_flow/v1')
    end
  end

  context 'for a subgroup' do
    before do
      allow(group.root_ancestor).to receive(:selected_foundational_flow_references).and_return(['test_flow/v1'])
      template_setting = build_stubbed(:namespace_template_setting, duo_template_project: template_project)
      allow(group).to receive_messages(root?: false, namespace_template_setting: template_setting)
    end

    let(:template_project) { build_stubbed(:project) }

    it 'lists the flows the top-level group picked, with no selection of its own', :aggregate_failures do
      expect(listed_flows.pluck('reference')).to contain_exactly('test_flow/v1')
      expect(settings).to include(selected_foundational_flow_references: '[]', group_is_root: 'false')
    end

    it 'serializes the template project of the subgroup' do
      expect(Gitlab::Json.safe_parse(settings[:duo_template_project])).to include('id' => template_project.id)
    end
  end

  context 'when the top-level group has a template project' do
    let(:template_project) { build_stubbed(:project, name: 'Template') }

    before do
      allow(group).to receive(:namespace_template_setting)
        .and_return(build_stubbed(:namespace_template_setting, duo_template_project: template_project))
    end

    it 'serializes the project' do
      expect(Gitlab::Json.safe_parse(settings[:duo_template_project])).to eq(
        'id' => template_project.id,
        'name' => 'Template',
        'name_with_namespace' => template_project.name_with_namespace,
        'full_path' => template_project.full_path,
        'avatar_url' => template_project.avatar_url
      )
    end
  end
end

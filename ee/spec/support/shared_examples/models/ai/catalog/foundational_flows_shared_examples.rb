# frozen_string_literal: true

RSpec.shared_examples 'flow with additional context resolver' do |resolver:, envelope_alias: nil|
  let(:resolved_context) do
    { 'foo' => 'bar' }
  end

  let(:runtime_context) do
    instance_double(::Ai::DuoWorkflows::AdditionalContext::RuntimeContext)
  end

  let(:additional_context) do
    ::Ai::DuoWorkflows::AdditionalContext::FoundationalFlowContextBuilder
      .new(flow: flow)
      .build(runtime_context: runtime_context)
  end

  let(:expected_categories) do
    [
      format(
        ::Ai::DuoWorkflows::AdditionalContext::FoundationalFlowContextBuilder::CONTEXT_CATEGORY,
        flow.flow_config_id
      ),
      envelope_alias
    ].compact.uniq
  end

  before do
    allow(flow).to receive(:resolve_additional_context_for).and_return(resolved_context)
  end

  it 'resolves additional context' do
    expect(flow.additional_context_resolver).to eq(resolver)
  end

  it 'adds an envelope for the derived category and the alias' do
    expect(additional_context.pluck('Category')).to match_array(expected_categories)
  end
end

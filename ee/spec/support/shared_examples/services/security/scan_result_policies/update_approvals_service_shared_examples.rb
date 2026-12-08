# frozen_string_literal: true

RSpec.shared_examples_for 'persists violation details' do
  let(:expected_context) { { 'pipeline_ids' => [pipeline.id], 'target_pipeline_ids' => [target_pipeline.id] } }

  it 'persists violation details' do
    execute

    expect(last_violation.violation_data)
      .to match(
        'violations' => {
          'scan_finding' => { 'uuids' => expected_violations }
        },
        'context' => expected_context
      )
  end
end

RSpec.shared_examples_for 'persists error in violation details' do
  let(:expected_context) { { 'pipeline_ids' => [pipeline.id], 'target_pipeline_ids' => [target_pipeline.id] } }

  it 'persists violation details' do
    execute

    expect(last_violation.violation_data)
      .to match(
        'errors' => [expected_error],
        'context' => expected_context
      )
  end
end

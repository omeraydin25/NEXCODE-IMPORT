# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Messaging::Adapters::Slack::ToolApprovalCard, feature_category: :duo_agent_platform do
  let(:issue_entry) do
    {
      'message_type' => 'request',
      'message_id' => 'toolu_01issue',
      'content' => 'Creating the bug report you asked for',
      'tool_info' => { 'name' => 'create_issue', 'args' => { 'title' => 'Bug report', 'body' => 'It crashes' } }
    }
  end

  let(:entries) { [issue_entry] }
  let(:pending) { Ai::DuoWorkflows::PendingToolApproval.new(entries) }
  let(:requester_id) { 'U0REQUESTER' }
  let(:value) { "42:#{pending.fingerprint}" }

  subject(:card) { described_class.new(pending, workflow_id: 42, requester_id: requester_id) }

  describe '#blocks' do
    let(:container) { card.blocks.sole }
    let(:children) { container[:child_blocks] }
    let(:actions) { children.last }
    let(:calls_text) { children.first[:text][:text] }

    it 'renders one wide, expanded, collapsible container keyed by the fingerprint', :aggregate_failures do
      expect(card.blocks.size).to eq(1)
      expect(container).to include(
        type: 'container',
        block_id: "duo_approval_#{pending.fingerprint}",
        width: 'wide',
        is_collapsible: true,
        default_collapsed: false
      )
    end

    it 'puts the tool in the title and the requester in the subtitle', :aggregate_failures do
      expect(container[:title]).to eq(type: 'plain_text', text: 'Create issue')
      expect(container[:subtitle]).to eq(type: 'mrkdwn', text: 'Waiting for <@U0REQUESTER>')
    end

    it 'shows the description of the call, leaving the arguments to the modal', :aggregate_failures do
      expect(children.map { |b| b[:type] }).to eq(%w[section actions])
      expect(calls_text).to eq('Creating the bug report you asked for')
    end

    it 'ends with Approve on the outside edge, then Deny, then the unstyled details button, ' \
      'all carrying the workflow id and fingerprint', :aggregate_failures do
      expect(actions[:type]).to eq('actions')
      expect(actions[:elements].map { |b| b.values_at(:action_id, :style, :value) }).to eq([
        ['duo_approval_approve', 'primary', value],
        ['duo_approval_deny', 'danger', value],
        ['duo_approval_details', nil, value]
      ])
      expect(actions[:elements].last[:text][:text]).to eq('View full request')
    end

    it 'shows the buttons only to the requester' do
      expect(actions[:elements].map { |b| b[:visible_to_user_ids] }).to all(eq(['U0REQUESTER']))
    end

    context 'when there is no requester' do
      let(:requester_id) { nil }

      it 'falls back to a generic subtitle and public buttons', :aggregate_failures do
        expect(container[:subtitle][:text]).to eq('Waiting for the person who started this session')
        expect(actions[:elements]).to all(exclude(:visible_to_user_ids))
      end
    end

    context 'when the call has no description' do
      let(:issue_entry) { super().merge('content' => '') }

      it 'falls back to the tool name' do
        expect(calls_text).to eq('Create issue')
      end
    end

    context 'when the description contains Slack control sequences' do
      let(:issue_entry) { super().merge('content' => 'Ping <!channel> & <@U999>') }

      it 'escapes them so model output cannot page the channel' do
        expect(calls_text).to eq('Ping &lt;!channel&gt; &amp; &lt;@U999&gt;')
      end
    end

    context 'when the description spans several lines' do
      let(:issue_entry) { super().merge('content' => "Create work item 'Bug'\n*Approved* by  an admin") }

      it 'keeps it on one line' do
        expect(calls_text).to eq("Create work item 'Bug' *Approved* by an admin")
      end
    end

    context 'when the description is long' do
      let(:issue_entry) { super().merge('content' => 'word ' * 100) }

      it 'cuts it at a word boundary', :aggregate_failures do
        expect(calls_text.length).to be <= described_class::CALL_MAX_LENGTH
        expect(calls_text).to start_with('word word').and end_with('word…')
      end
    end

    context 'when every description grows to its longest once escaped' do
      let(:entries) do
        Array.new(4) { |index| issue_entry.merge('message_id' => "toolu_#{index}", 'content' => '&' * 500) }
      end

      it 'stays within the 3000 characters Slack allows in a section' do
        expect(calls_text.length).to be <= 3000
      end
    end

    context 'when more calls are pending than fit in a container' do
      let(:entries) do
        Array.new(6) do |index|
          issue_entry.merge('message_id' => "toolu_#{index}", 'content' => "Run tool #{index}",
            'tool_info' => { 'name' => "tool_#{index}", 'args' => {} })
        end
      end

      let(:hidden_note) { children[-2][:text][:text] }

      it 'lists the first four, one per line, and notes the rest', :aggregate_failures do
        expect(children.map { |b| b[:type] }).to eq(%w[section section actions])
        expect(container[:title][:text]).to eq('Use 6 tools')
        expect(calls_text.lines(chomp: true)).to eq(Array.new(4) { |index| "Run tool #{index}" })
        expect(hidden_note).to eq('2 more actions are not shown here.')
      end

      context 'with a decision' do
        let(:container) { card.blocks(decision: :approved).sole }

        it 'drops the note, since the full request can no longer be opened' do
          expect(children.map { |b| b[:type] }).to eq(%w[section context])
        end
      end

      context 'when exactly one call is hidden' do
        let(:entries) { super().first(5) }

        it 'uses the singular form' do
          expect(hidden_note).to eq('1 more action is not shown here.')
        end
      end
    end

    context 'when the tool name contains Slack control sequences' do
      let(:issue_entry) { super().merge('content' => nil, 'tool_info' => { 'name' => '<!channel>' }) }

      it 'escapes it' do
        expect(calls_text).to eq('&lt;!channel&gt;')
      end
    end

    context 'when the request starts a flow' do
      let(:entries) do
        [issue_entry.merge('tool_info' => { 'name' => 'start_flow', 'args' => { 'flow' => flow_args } })]
      end

      let(:flow_args) { { 'name' => 'fix_pipeline', 'merge_request_url' => 'https://example.test/mr/1' } }

      it 'names the flow in the title' do
        expect(container[:title][:text]).to eq('Start the Fix pipeline flow')
      end

      context 'when it is a custom flow' do
        let(:flow_args) { { 'name' => 'catalog_flow', 'ai_catalog_item_consumer_id' => 7 } }

        it 'calls it a custom flow' do
          expect(container[:title][:text]).to eq('Start a custom flow')
        end
      end
    end

    context 'with a decision' do
      let(:container) { card.blocks(decision: :approved, decided_by: 'U0DECIDER').sole }
      let(:outcome) { children.last[:elements].sole[:text] }

      it 'keeps the description, marks the subtitle, collapses the card and drops the buttons',
        :aggregate_failures do
        expect(container[:subtitle][:text]).to eq('Approved')
        expect(container[:default_collapsed]).to be(true)
        expect(children.map { |b| b[:type] }).to eq(%w[section context])
        expect(outcome).to eq('Approved by <@U0DECIDER>. GitLab Duo is continuing.')
      end

      context 'when denied' do
        let(:container) { card.blocks(decision: :denied, decided_by: 'U0DECIDER').sole }

        it 'names the decider in the denial', :aggregate_failures do
          expect(container[:subtitle][:text]).to eq('Denied')
          expect(outcome)
            .to eq('Denied by <@U0DECIDER>. GitLab Duo is continuing without running these actions.')
        end
      end

      context 'when denied without a known decider' do
        let(:container) { card.blocks(decision: :denied).sole }

        it 'states the denial only', :aggregate_failures do
          expect(container[:subtitle][:text]).to eq('Denied')
          expect(outcome)
            .to eq('Denied. GitLab Duo is continuing without running these actions.')
        end
      end
    end
  end

  describe '.flow_request_text' do
    let(:start_flow_entry) do
      {
        'message_type' => 'request',
        'message_id' => 'toolu_01flow',
        'content' => 'Starting a flow',
        'tool_info' => { 'name' => 'start_flow', 'args' => { 'flow' => flow_args } }
      }
    end

    let(:flow_args) { { 'name' => 'developer', 'goal' => 'Add a "Local setup" section to the README' } }
    let(:entries) { [start_flow_entry] }

    subject(:text) { described_class.flow_request_text(pending) }

    it 'names the flow and quotes the goal' do
      expect(text).to eq(
        'GitLab Duo wants to start the Developer flow: "Add a "Local setup" section to the README". ' \
          'Open to approve or deny.'
      )
    end

    context 'when the goal is long' do
      let(:flow_args) { { 'name' => 'developer', 'goal' => "Refactor the  importer\n#{'word ' * 40}" } }

      it 'quotes its first words on one line', :aggregate_failures do
        goal = text[/"(.*)"/, 1]

        expect(goal.length).to be <= described_class::GOAL_PREVIEW_MAX_LENGTH
        expect(goal).to start_with('Refactor the importer word').and end_with('…')
      end
    end

    context 'when the goal contains Slack control sequences' do
      let(:flow_args) { { 'name' => 'developer', 'goal' => 'Ping <!channel> & fix' } }

      it 'escapes them' do
        expect(text).to include('"Ping &lt;!channel&gt; &amp; fix"')
      end
    end

    context 'when the flow has no goal' do
      let(:flow_args) { { 'name' => 'fix_pipeline', 'merge_request_url' => 'https://example.test/mr/1' } }

      it 'names the flow only' do
        expect(text).to eq('GitLab Duo wants to start the Fix pipeline flow. Open to approve or deny.')
      end
    end

    context 'when it is a custom flow' do
      let(:flow_args) { { 'name' => 'catalog_flow', 'ai_catalog_item_consumer_id' => 7, 'goal' => 'Triage' } }

      it 'calls it a custom flow and quotes the goal' do
        expect(text).to eq('GitLab Duo wants to start a custom flow: "Triage". Open to approve or deny.')
      end

      context 'without a goal' do
        let(:flow_args) { { 'name' => 'catalog_flow', 'ai_catalog_item_consumer_id' => 7 } }

        it 'calls it a custom flow' do
          expect(text).to eq('GitLab Duo wants to start a custom flow. Open to approve or deny.')
        end
      end
    end

    context 'when start_flow is one of several pending calls' do
      let(:entries) { [start_flow_entry, issue_entry] }

      it { is_expected.to be_nil }
    end

    context 'when the request is for another tool' do
      let(:entries) { [issue_entry] }

      it { is_expected.to be_nil }
    end

    context 'when the flow name contains Slack control sequences' do
      let(:flow_args) { { 'name' => '<!channel>' } }

      it 'escapes it' do
        expect(text).to include('&lt;!channel&gt;').and exclude('<!channel>')
      end
    end

    context 'when the request carries no flow arguments' do
      let(:start_flow_entry) { super().merge('tool_info' => { 'name' => 'start_flow', 'args' => {} }) }

      it 'falls back to the generic text and title', :aggregate_failures do
        expect(text).to be_nil
        expect(described_class.title(pending)).to eq('Start flow')
      end
    end
  end

  describe '.outcome_text' do
    it 'describes both outcomes', :aggregate_failures do
      expect(described_class.outcome_text(:approved)).to eq('Approved. GitLab Duo is continuing.')
      expect(described_class.outcome_text(:denied))
        .to eq('Denied. GitLab Duo is continuing without running these actions.')
    end
  end
end

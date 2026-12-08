# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::SessionUrl, feature_category: :duo_agent_platform do
  describe '.parse_id' do
    let(:project) { build_stubbed(:project, namespace: build_stubbed(:group, parent: build_stubbed(:group))) }
    let(:project_workflow) { build_stubbed(:duo_workflows_workflow, id: 42, project: project, namespace: nil) }
    let(:group_workflow) do
      build_stubbed(:duo_workflows_workflow, id: 43, project: nil, namespace: build_stubbed(:group))
    end

    it 'is the inverse of Workflow#web_url for a project session' do
      expect(described_class.parse_id(project_workflow.web_url)).to eq(42)
    end

    it 'accepts a trailing slash, query or fragment' do
      url = project_workflow.web_url

      expect(described_class.parse_id("#{url}/")).to eq(42)
      expect(described_class.parse_id("#{url}?tab=logs")).to eq(42)
      expect(described_class.parse_id("#{url}#step-3")).to eq(42)
    end

    it 'parses an id of up to 19 digits' do
      big = build_stubbed(:duo_workflows_workflow, id: 10**18, project: project, namespace: nil)

      expect(described_class.parse_id(big.web_url)).to eq(10**18)
    end

    it 'rejects values longer than the maximum before matching' do
      url = project_workflow.web_url
      padding = 'a' * (described_class::MAX_LENGTH - url.length)

      expect(described_class.parse_id("#{url}##{padding}")).to be_nil
      expect(described_class.parse_id("#{url}##{padding[1..]}")).to eq(42)
    end

    it 'does not recognise a group session URL' do
      expect(described_class.parse_id(group_workflow.web_url)).to be_nil
    end

    it 'returns nil for anything that is not a session URL on this instance' do
      base = "#{Gitlab.config.gitlab.url}/#{project.full_path}"

      [
        nil,
        42,
        '',
        'javascript:alert(1)',
        "https://example.com/#{project.full_path}/-/automate/agent-sessions/42",
        base,
        "#{base}/-/automate/agent-sessions",
        "#{base}/-/automate/agent-sessions/abc",
        "#{base}/-/automate/agent-sessions/#{'9' * 20}",
        "#{Gitlab.config.gitlab.url}/-/automate/agent-sessions/42"
      ].each do |value|
        expect(described_class.parse_id(value)).to be_nil, "expected #{value.inspect} not to parse"
      end
    end
  end
end

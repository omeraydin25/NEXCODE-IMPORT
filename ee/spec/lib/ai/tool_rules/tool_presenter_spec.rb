# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Ai::ToolRules::ToolPresenter, feature_category: :duo_agent_platform do
  describe '.display_name_for' do
    it 'converts snake_case tool names to human readable format' do
      expect(described_class.display_name_for('create_issue')).to eq('Create Issue')
      expect(described_class.display_name_for('run_git_command')).to eq('Run Git Command')
      expect(described_class.display_name_for('read_file')).to eq('Read File')
    end

    it 'handles acronyms correctly' do
      expect(described_class.display_name_for('ci_linter')).to eq('CI Linter')
      expect(described_class.display_name_for('ascp_create_scan')).to eq('ASCP Create Scan')
      expect(described_class.display_name_for('gitlab_graphql')).to eq('GitLab GraphQL')
      expect(described_class.display_name_for('run_glql_query')).to eq('Run GLQL Query')
      expect(described_class.display_name_for('submit_mr_review')).to eq('Submit MR Review')
      expect(described_class.display_name_for('list_mr_discussions')).to eq('List MR Discussions')
      expect(described_class.display_name_for(
        'post_sast_fp_analysis_to_gitlab'
      )).to eq('Post SAST False Positive Analysis to GitLab')
    end

    it 'handles the double underscore edge case' do
      expect(described_class.display_name_for('gitlab__user_search')).to eq('GitLab User Search')
    end
  end

  describe '.default_access_for' do
    it 'returns ask for a write tool, with background relaxed to allow' do
      expect(described_class.default_access_for('create_issue')).to eq(
        web_access: 'ask', local_access: 'ask', background_access: 'allow',
        messaging_access: 'ask'
      )
    end

    it 'returns allow for a preapproved read tool' do
      read_tool = Ai::ToolRules::Registry::PRIVILEGE_GROUP_MAPPING[:read_only_gitlab].first

      expect(described_class.default_access_for(read_tool)).to eq(
        web_access: 'allow', local_access: 'allow', background_access: 'allow',
        messaging_access: 'allow'
      )
    end

    it 'returns allow for a first-party client tool only when the namespace has it', :aggregate_failures do
      first_party_tools = Ai::ToolRules::FirstPartyTools.new(%w[mcp__duo__review])

      expect(described_class.default_access_for('mcp__duo__review', first_party_tools: first_party_tools)).to eq(
        web_access: 'allow', local_access: 'allow', background_access: 'allow',
        messaging_access: 'allow'
      )
      expect(described_class.default_access_for('mcp__duo__review')).to eq(
        web_access: 'ask', local_access: 'ask', background_access: 'allow',
        messaging_access: 'ask'
      )
    end

    context 'when fail-closed' do
      it 'shows deny on background for a write tool and allow for a read tool', :aggregate_failures do
        read_tool = Ai::ToolRules::Registry::PRIVILEGE_GROUP_MAPPING[:read_only_gitlab].first

        expect(described_class.default_access_for('create_issue', fail_closed: true)).to eq(
          web_access: 'ask', local_access: 'ask', background_access: 'deny',
          messaging_access: 'ask'
        )
        expect(described_class.default_access_for(read_tool, fail_closed: true)[:background_access]).to eq('allow')
      end
    end
  end

  describe '.default_access_for with relaxed defaults' do
    it 'shows allow on every surface for a tool on the relaxed list', :aggregate_failures do
      expect(described_class.default_access_for('create_issue', relaxed: true)).to eq(
        web_access: 'allow', local_access: 'allow', background_access: 'allow',
        messaging_access: 'allow'
      )
    end

    it 'keeps ask for a write tool held back from the relaxed list', :aggregate_failures do
      %w[create_commit dismiss_vulnerability create_vulnerability_issue].each do |tool_name|
        expect(described_class.default_access_for(tool_name, relaxed: true)).to eq(
          web_access: 'ask', local_access: 'ask', background_access: 'allow',
          messaging_access: 'ask'
        )
      end
    end

    it 'keeps the strict fail-closed default on background', :aggregate_failures do
      expect(described_class.default_access_for('create_issue', relaxed: true, fail_closed: true)).to eq(
        web_access: 'allow', local_access: 'allow', background_access: 'deny',
        messaging_access: 'allow'
      )
    end

    it 'lets an explicit ask rule win over the relaxed default' do
      row = described_class.tool_rule_for('create_issue', namespace_rule: { web_access: 'ask' },
        project_rule: nil, project_scoped: false, relaxed: true)

      expect(row.slice(:web_access, :local_access)).to eq(web_access: 'ask', local_access: 'allow')
    end
  end

  describe '.tool_rule_for' do
    let(:project_rule) { { background_access: 'allow' } }

    def background_access(namespace_rule:, fail_closed:)
      described_class.tool_rule_for('run_command', namespace_rule: namespace_rule, project_rule: project_rule,
        project_scoped: true, fail_closed: fail_closed)[:background_access]
    end

    it 'shows the project allow without fail-closed' do
      expect(background_access(namespace_rule: nil, fail_closed: false)).to eq('allow')
    end

    it 'shows deny when the project allow would loosen the fail-closed default' do
      expect(background_access(namespace_rule: nil, fail_closed: true)).to eq('deny')
    end

    it 'shows deny when a namespace Cloud block applies to an unset Background value' do
      expect(background_access(namespace_rule: { web_access: 'deny' }, fail_closed: false)).to eq('deny')
    end

    it 'shows a set Background value over a Cloud block in the same rule' do
      row = described_class.tool_rule_for('run_command',
        namespace_rule: { web_access: 'ask', background_access: 'allow' }, project_rule: nil, project_scoped: false)

      expect(row[:background_access]).to eq('allow')
    end

    it 'gives an unset Background cell the inherited value as its default', :aggregate_failures do
      blocked = described_class.tool_rule_for('run_command', namespace_rule: { web_access: 'ask' },
        project_rule: nil, project_scoped: false)
      open = described_class.tool_rule_for('run_command', namespace_rule: { web_access: 'allow' },
        project_rule: nil, project_scoped: false)

      expect(blocked[:default_access][:background_access]).to eq('deny')
      expect(open[:default_access][:background_access]).to eq('allow')
    end

    it 'shows a project Background allow over its own Cloud block when fail-closed allows the tool' do
      read_tool = Ai::ToolRules::Registry::PRIVILEGE_GROUP_MAPPING[:read_only_gitlab].first
      row = described_class.tool_rule_for(read_tool, namespace_rule: nil,
        project_rule: { web_access: 'deny', background_access: 'allow' }, project_scoped: true, fail_closed: true)

      expect(row[:background_access]).to eq('allow')
    end

    it 'shows the project allow when the namespace rule allows the tool' do
      expect(background_access(namespace_rule: { background_access: 'allow' }, fail_closed: true)).to eq('allow')
    end

    describe 'messaging_access' do
      def messaging_access(namespace_rule:, project_rule: nil, relaxed: false)
        described_class.tool_rule_for('create_issue', namespace_rule: namespace_rule, project_rule: project_rule,
          project_scoped: project_rule.present?, relaxed: relaxed)[:messaging_access]
      end

      it 'shows the web rule while messaging_access is not set' do
        expect(messaging_access(namespace_rule: { web_access: 'deny' })).to eq('deny')
      end

      it 'shows messaging_access over the web rule once set' do
        expect(messaging_access(namespace_rule: { web_access: 'deny', messaging_access: 'allow' })).to eq('allow')
      end

      it 'shows the web default, including relaxed defaults, with no rule', :aggregate_failures do
        expect(messaging_access(namespace_rule: nil)).to eq('ask')
        expect(messaging_access(namespace_rule: nil, relaxed: true)).to eq('allow')
      end

      it 'applies the stricter of the group value and the project web rule', :aggregate_failures do
        expect(messaging_access(namespace_rule: { messaging_access: 'allow' }, project_rule: { web_access: 'deny' }))
          .to eq('deny')
        expect(messaging_access(namespace_rule: { web_access: 'deny' }, project_rule: { messaging_access: 'ask' }))
          .to eq('deny')
      end

      it 'reports only the stored value as configured' do
        row = described_class.tool_rule_for('create_issue', namespace_rule: { web_access: 'deny' },
          project_rule: nil, project_scoped: false)

        expect(row[:configured_access][:messaging_access]).to be_nil
      end
    end

    it 'leaves the web and local values to the rules' do
      row = described_class.tool_rule_for('run_command', namespace_rule: nil,
        project_rule: { web_access: 'allow', local_access: 'allow' }, project_scoped: true, fail_closed: true)

      expect(row).to include(web_access: 'allow', local_access: 'allow')
    end
  end
end

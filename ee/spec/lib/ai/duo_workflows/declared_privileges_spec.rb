# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::DeclaredPrivileges, feature_category: :duo_agent_platform do
  let(:privileges) { ::Ai::DuoWorkflows::Workflow::AgentPrivileges }
  let(:declared) { [privileges::READ_WRITE_FILES, privileges::READ_ONLY_GITLAB, privileges::RUN_COMMANDS] }
  let(:declared_pre_approved) { [privileges::READ_ONLY_GITLAB] }
  let(:definition) do
    instance_double(
      ::Ai::Catalog::FoundationalFlow, agent_privileges: declared, pre_approved_agent_privileges: declared_pre_approved
    )
  end

  describe '.with_read_only_forms' do
    it 'adds the read-only form of each read-write privilege' do
      expect(described_class.with_read_only_forms([privileges::READ_WRITE_FILES, privileges::READ_WRITE_GITLAB]))
        .to contain_exactly(
          privileges::READ_WRITE_FILES, privileges::READ_ONLY_FILES,
          privileges::READ_WRITE_GITLAB, privileges::READ_ONLY_GITLAB
        )
    end

    it 'keeps an empty list empty' do
      expect(described_class.with_read_only_forms([])).to eq([])
    end
  end

  describe '.limit' do
    it 'drops a privilege the flow does not declare' do
      expect(described_class.limit([privileges::RUN_COMMANDS, privileges::START_FLOWS], definition))
        .to eq([privileges::RUN_COMMANDS])
    end

    it 'keeps the read-only form of a declared read-write privilege' do
      expect(described_class.limit([privileges::READ_ONLY_FILES], definition)).to eq([privileges::READ_ONLY_FILES])
    end

    it 'narrows a requested read-write privilege to its declared read-only form' do
      expect(described_class.limit([privileges::READ_WRITE_GITLAB], definition)).to eq([privileges::READ_ONLY_GITLAB])
    end

    it 'never caps RUN_MCP_TOOLS' do
      expect(described_class.limit([privileges::RUN_MCP_TOOLS], definition)).to eq([privileges::RUN_MCP_TOOLS])
    end

    it 'returns an empty list for an empty request' do
      expect(described_class.limit([], definition)).to eq([])
    end
  end

  describe '.apply!' do
    subject(:apply) { described_class.apply!(params, definition) }

    context 'without lists, for a non-local session' do
      let(:params) { { environment: 'web' } }

      it 'uses the declaration' do
        apply

        expect(params[:agent_privileges]).to match_array(declared)
        expect(params[:pre_approved_agent_privileges]).to eq(declared_pre_approved)
      end
    end

    context 'without lists, for a local session' do
      let(:params) { { environment: 'ide' } }

      it 'limits the platform defaults and keeps the column-default pre-approvals' do
        apply

        expect(params[:agent_privileges]).to match_array(
          [privileges::READ_WRITE_FILES, privileges::READ_ONLY_GITLAB, privileges::RUN_COMMANDS,
            privileges::RUN_MCP_TOOLS]
        )
        expect(params[:pre_approved_agent_privileges])
          .to match_array([privileges::READ_WRITE_FILES, privileges::READ_ONLY_GITLAB])
      end
    end

    context 'with client lists' do
      let(:params) do
        {
          environment: 'web',
          agent_privileges: [privileges::READ_ONLY_GITLAB, privileges::START_FLOWS],
          pre_approved_agent_privileges: [privileges::READ_ONLY_GITLAB, privileges::RUN_COMMANDS]
        }
      end

      it 'limits the privileges and keeps pre-approvals within what was granted' do
        apply

        expect(params[:agent_privileges]).to eq([privileges::READ_ONLY_GITLAB])
        expect(params[:pre_approved_agent_privileges]).to eq([privileges::READ_ONLY_GITLAB])
      end
    end

    context 'with empty lists' do
      let(:params) { { environment: 'web', agent_privileges: [], pre_approved_agent_privileges: [] } }

      it 'grants nothing' do
        apply

        expect(params[:agent_privileges]).to eq([])
        expect(params[:pre_approved_agent_privileges]).to eq([])
      end
    end
  end
end

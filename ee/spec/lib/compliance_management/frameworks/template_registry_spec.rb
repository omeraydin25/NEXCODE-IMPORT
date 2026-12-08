# frozen_string_literal: true

require 'fast_spec_helper'
require 'global_id'

RSpec.describe ComplianceManagement::Frameworks::TemplateRegistry, feature_category: :compliance_management do
  after do
    described_class.reset!
  end

  describe '.all' do
    it 'returns all templates' do
      templates = described_class.all

      expect(templates).to be_an(Array)
      expect(templates.size).to be >= 2
    end

    it 'returns templates with expected attributes' do
      template = described_class.all.find { |t| t.id == 'soc2' }

      expect(template).to be_present
      expect(template.id).to eq('soc2')
      expect(template.template_version).to eq(1)
      expect(template.name).to eq('SOC 2')
      expect(template.description).to be_present
      expect(template.color).to be_present
      expect(template.requirements).to be_an(Array)
      expect(template.requirements).not_to be_empty
      expect(template.json).to be_a(String)
      expect(::Gitlab::Json.safe_parse(template.json)).to be_a(Hash)
    end

    it 'derives id from filename' do
      template_ids = described_class.all.map(&:id)

      expect(template_ids).to include('soc2', 'tisax', 'eu_ai_act', 'nist_ai_rmf', 'pci_dss_v4-0-1')
    end

    it 'caches the result' do
      expect(described_class.all).to equal(described_class.all)
    end
  end

  describe 'eu_ai_act template' do
    let(:template) { described_class.find('eu_ai_act') }

    it 'is available as an out-of-the-box template' do
      expect(template).to be_present
      expect(template.name).to eq('EU AI Act')
      expect(template.template_version).to eq(3)
    end

    it 'maps each control to an article' do
      controls_by_requirement = template.requirements.to_h do |requirement|
        [requirement['name'], requirement['controls'].map { |control| control['name'] }]
      end

      expect(controls_by_requirement).to eq(
        'Article 4a Processing of special categories of personal data for bias detection and correction' =>
          %w[strict_permissions_for_repo review_and_remove_inactive_users],
        'Article 10 Data and data governance' => %w[model_experiments_access_level_configured],
        'Article 12 Record-keeping' => %w[duo_agentic_flow_audit_events_streaming],
        'Article 14 Human oversight' =>
          %w[duo_agentic_flow_governance_oversight_configured delete_tools_require_approval],
        'Article 15(1) Accuracy, robustness and cybersecurity' => %w[
          scanner_sast_running
          scanner_dep_scanning_running
          scanner_container_scanning_running
          vulnerabilities_slo_days_over_threshold
        ],
        'Article 15(4) Resilience to errors, faults and inconsistencies' =>
          %w[error_tracking_enabled issue_tracking_enabled],
        'Article 15(5) Resilience against exploitation of system vulnerabilities' => %w[
          scanner_sast_running
          scanner_dep_scanning_running
          scanner_container_scanning_running
          vulnerabilities_slo_days_over_threshold
          push_protection_enabled
        ],
        'Article 15(5) Protection against AI-specific vulnerabilities' => %w[model_registry_access_level_configured],
        'Article 20 Corrective actions and duty of information' => %w[issue_tracking_enabled error_tracking_enabled],
        'Article 72 Post-market monitoring' => %w[error_tracking_enabled issue_tracking_enabled],
        'Article 73 Reporting of serious incidents' => %w[issue_tracking_enabled error_tracking_enabled]
      )
    end

    it 'only references controls defined in compliance_controls.yml' do
      defined_controls = YAML.safe_load_file(
        Rails.root.join('ee/config/compliance_management/compliance_controls.yml')
      ).fetch('controls').keys

      referenced = template.requirements.flat_map do |requirement|
        requirement['controls'].map { |control| control['expression']['field'] }
      end

      expect(defined_controls).to include(*referenced)
    end
  end

  describe 'nist_ai_rmf template' do
    let(:template) { described_class.find('nist_ai_rmf') }

    it 'is available as an out-of-the-box template' do
      expect(template).to be_present
      expect(template.name).to eq('NIST AI RMF')
      expect(template.template_version).to eq(3)
    end

    it 'maps each control to a NIST AI 600-1 action' do
      controls_by_requirement = template.requirements.to_h do |requirement|
        [requirement['name'], requirement['controls'].map { |control| control['name'] }]
      end

      model_access_controls = %w[model_registry_access_level_configured model_experiments_access_level_configured]

      expect(controls_by_requirement).to eq(
        'GV-1.6-001 AI system inventory' => model_access_controls,
        'GV-1.6-003 Inventory entry details' => model_access_controls,
        'MS-2.6-004 Review AI outputs, including generated code' => %w[
          scanner_sast_running
          scanner_code_quality_running
          minimum_approvals_required_2
          merge_request_prevent_author_approval
        ],
        'MS-2.7-001 Security measures' => %w[
          scanner_dep_scanning_running
          scanner_container_scanning_running
          scanner_sast_running
          scanner_secret_detection_running
          delete_tools_require_approval
        ],
        'MS-2.7-006 Rate of implementing security recommendations' => %w[vulnerabilities_slo_days_over_threshold],
        'MS-2.8-003 Version control across the AI lifecycle' => %w[
          require_signed_commits
          force_push_disabled
          default_branch_protected
          branch_deletion_disabled
          duo_agentic_flow_audit_events_streaming
        ],
        'MS-2.9-002 Model details documentation' => model_access_controls,
        'MG-2.2-001 Compare AI outputs against risk tolerance' => %w[
          minimum_approvals_required_2
          merge_request_prevent_author_approval
          code_owner_approval_required
          duo_agentic_flow_governance_oversight_configured
        ],
        'MG-3.1-002 Value-chain risk testing' => %w[scanner_dep_scanning_running scanner_container_scanning_running],
        'MG-3.2-002 Pre-trained model adaptation documentation' => model_access_controls,
        'MG-3.2-003 Training data and architecture documentation' => model_access_controls,
        'MG-4.3-002 Record and track AI errors and near-misses' => %w[issue_tracking_enabled error_tracking_enabled]
      )
    end

    it 'only references controls defined in compliance_controls.yml' do
      defined_controls = YAML.safe_load_file(
        Rails.root.join('ee/config/compliance_management/compliance_controls.yml')
      ).fetch('controls').keys

      referenced = template.requirements.flat_map do |requirement|
        requirement['controls'].map { |control| control['name'] }
      end

      expect(defined_controls).to include(*referenced)
    end
  end

  describe 'pci_dss_v4-0-1 template' do
    let(:template) { described_class.find('pci_dss_v4-0-1') }

    it 'is available as an out-of-the-box template', :aggregate_failures do
      expect(template).to be_present
      expect(template.name).to eq('PCI DSS v4.0.1')
      expect(template.template_version).to eq(1)
    end

    it 'only references controls defined in compliance_controls.yml' do
      defined_controls = YAML.safe_load_file(
        Rails.root.join('ee/config/compliance_management/compliance_controls.yml')
      ).fetch('controls').keys

      referenced = template.requirements.flat_map do |requirement|
        requirement['controls'].map { |control| control['name'] }
      end

      expect(defined_controls).to include(*referenced)
    end

    it 'uses the predefined expression for each control', :aggregate_failures do
      predefined = ::Gitlab::Json.safe_parse(
        File.read(Rails.root.join('ee/config/compliance_management/requirement_controls.json'))
      ).to_h { |control| [control['id'], control['expression']] }

      template.requirements.each do |requirement|
        requirement['controls'].each do |control|
          expected = predefined[control['name']]
          message = "#{requirement['name']} #{control['name']}: expected #{expected}, got #{control['expression']}"

          expect(control['expression']).to eq(expected), message
        end
      end
    end
  end

  describe '.find' do
    it 'returns the template matching the given id' do
      template = described_class.find('soc2')

      expect(template).to be_present
      expect(template.id).to eq('soc2')
    end

    it 'returns nil when no template matches' do
      expect(described_class.find('nonexistent')).to be_nil
    end
  end

  describe '.reset!' do
    it 'clears the cached templates' do
      first_call = described_class.all
      described_class.reset!
      second_call = described_class.all

      expect(first_call).not_to equal(second_call)
    end
  end
end

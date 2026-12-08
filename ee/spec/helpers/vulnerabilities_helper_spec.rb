# frozen_string_literal: true

require 'spec_helper'

RSpec.describe VulnerabilitiesHelper, feature_category: :vulnerability_management do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :repository, :public) }
  let_it_be(:pipeline) { create(:ci_pipeline, :success, project: project) }
  let_it_be_with_refind(:finding) { create(:vulnerabilities_finding, :with_pipeline, :with_cve, :with_token_status, token_status: :active, project: project, severity: :high) }
  let_it_be(:cve_enrichment_object) { create(:pm_cve_enrichment, cve: finding.cve_value) }
  let_it_be(:vulnerability_author) { create(:user) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }

  let_it_be(:cvss_data) do
    [
      {
        'vector' => 'CVSS:4.0/AV:N/AC:L/AT:N/PR:N/UI:N/VC:L/VI:L/VA:L/SC:N/SI:N/SA:N/E:P',
        'vendor' => 'GitLab'
      },
      {
        'vector' => 'CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H',
        'vendor' => 'GitLab'
      }
    ]
  end

  let(:vulnerability) do
    create(:vulnerability, title: "My vulnerability", project: project, vulnerability_finding: finding,
      findings: [finding], author: vulnerability_author, cvss: cvss_data)
  end

  before do
    allow(helper).to receive(:current_user).and_return(user)
  end

  RSpec.shared_examples 'vulnerability properties' do
    let(:vulnerability_serializer_hash) do
      vulnerability.slice(
        :id,
        :title,
        :state,
        :severity,
        :report_type,
        :resolved_on_default_branch,
        :project_default_branch,
        :resolved_by_id,
        :dismissed_by_id,
        :confirmed_by_id
      )
    end

    let(:finding_serializer_hash) do
      finding.slice(
        :description,
        :identifiers,
        :links,
        :location,
        :name,
        :issue_feedback,
        :project,
        :remediations,
        :solution,
        :uuid,
        :details
      )
    end

    let(:desired_serializer_fields) { %i[metadata identifiers name issue_feedback merge_request_feedback project scanner uuid details dismissal_feedback state_transitions issue_links merge_request_links] }

    before do
      vulnerability_serializer_stub = instance_double(VulnerabilitySerializer)
      allow(VulnerabilitySerializer).to receive(:new).and_return(vulnerability_serializer_stub)
      allow(vulnerability_serializer_stub).to receive(:represent).with(vulnerability).and_return(
        vulnerability_serializer_hash
      )

      finding_serializer_stub = instance_double(Vulnerabilities::FindingSerializer)
      allow(Vulnerabilities::FindingSerializer).to receive(:new).and_return(finding_serializer_stub)
      allow(finding_serializer_stub).to receive(:represent).with(finding, only: desired_serializer_fields).and_return(
        finding_serializer_hash
      )
      allow(finding_serializer_stub).to receive(:represent).with(finding, only: %i[false_positive]).and_return({})
    end

    around do |example|
      freeze_time { example.run }
    end

    it 'has expected vulnerability properties' do
      expect(subject).to include(
        timestamp: Time.now.to_i,
        new_issue_url: "/#{project.full_path}/-/issues/new?vulnerability_id=#{vulnerability.id}",
        create_jira_issue_url: nil,
        related_jira_issues_path: "/#{project.full_path}/-/integrations/jira/issues?state=all&vulnerability_ids%5B%5D=#{vulnerability.id}",
        jira_integration_settings_path: "/#{project.full_path}/-/settings/integrations/jira/edit",
        create_mr_url: "/#{project.full_path}/-/vulnerability_feedback",
        discussions_url: "/#{project.full_path}/-/security/vulnerabilities/#{vulnerability.id}/discussions",
        notes_url: "/#{project.full_path}/-/security/vulnerabilities/#{vulnerability.id}/notes",
        related_issues_help_path: kind_of(String),
        pipeline: anything,
        can_modify_related_issues: false
      )
    end

    it 'includes the serialized vulnerability and finding data' do
      expect(subject).to include(vulnerability_serializer_hash, finding_serializer_hash)
    end

    context 'when the issues are disabled for the project' do
      before do
        allow(project).to receive(:issues_enabled?).and_return(false)
      end

      it 'has `new_issue_url` set as nil' do
        expect(subject).to include(new_issue_url: nil)
      end
    end
  end

  describe '#vulnerability_details_app_data' do
    subject { helper.vulnerability_details_app_data(vulnerability, pipeline, project, []) }

    let_it_be(:jira_integration) do
      create(:jira_integration, project: project, issues_enabled: true, project_key: 'FE', project_keys: %w[FE BE],
        vulnerabilities_enabled: true, vulnerabilities_issuetype: '10001', customize_jira_issue_enabled: false)
    end

    before do
      allow(helper).to receive(:can?).and_return(true)
      allow(vulnerability.project).to receive(:jira_integration).and_return(jira_integration)
      allow(jira_integration).to receive(:new_issue_url_with_predefined_fields).and_return('https://jira.example.com/new')
    end

    it 'returns details app data' do
      expect(subject).to match(
        a_hash_including(
          project_full_path: %r{namespace\d+/project-\d+},
          commit_path_template: %r{/namespace\d+/project-\d+/-/commit/\$COMMIT_SHA},
          can_view_false_positive: 'false',
          customize_jira_issue_enabled: 'false',
          experiment_features_enabled: 'false',
          duo_agent_platform_available: be_in(%w[true false]),
          can_create_secret_from_leaked_token: be_in(%w[true false]),
          duo_secret_detection_fp_enabled: be_in(%w[true false]),
          duo_sast_false_positive_detection_enabled: be_in(%w[true false]),
          duo_vulnerability_context_analysis_enabled: 'false',
          secrets_manager_cta: kind_of(String)
        )
      )
      expect(Gitlab::Json.parse(subject[:vulnerability])['severity']).to eq('high')
    end

    # End-to-end check that the report type reaches the secrets manager CTA
    # payload: kind_of(String) above also passes for the empty "{}".
    describe 'secrets_manager_cta' do
      context 'with a secret_detection vulnerability' do
        before do
          allow(vulnerability).to receive(:report_type).and_return('secret_detection')
        end

        it 'serializes the CTA payload with the secrets path' do
          expect(Gitlab::Json.parse(subject[:secrets_manager_cta])).to include(
            'secrets_path' => project_secrets_path(project)
          )
        end
      end

      context 'with a non-secret-detection vulnerability' do
        before do
          allow(vulnerability).to receive(:report_type).and_return('sast')
        end

        it 'serializes an empty payload' do
          expect(subject[:secrets_manager_cta]).to eq('{}')
        end
      end
    end

    context 'when root_ancestor has namespace_settings with experiment_features_enabled as nil' do
      before do
        project.root_ancestor.create_namespace_settings!
      end

      it 'sets experiment_features_enabled to false' do
        expect(subject[:experiment_features_enabled]).to eq('false')
      end
    end

    context 'when root_ancestor has experiment_features_enabled set to false' do
      before do
        project.root_ancestor.create_namespace_settings!(experiment_features_enabled: false)
      end

      it 'sets experiment_features_enabled to false' do
        expect(subject[:experiment_features_enabled]).to eq('false')
      end
    end

    context 'when root_ancestor has experiment_features_enabled set to true' do
      before do
        project.root_ancestor.create_namespace_settings!(experiment_features_enabled: true)
      end

      it 'sets experiment_features_enabled to true' do
        expect(subject[:experiment_features_enabled]).to eq('true')
      end
    end

    describe 'can_create_secret_from_leaked_token' do
      context 'with a secret_detection vulnerability' do
        before do
          allow(vulnerability).to receive(:report_type).and_return('secret_detection')
        end

        it 'is true when the user can create project secrets' do
          expect(subject[:can_create_secret_from_leaked_token]).to eq('true')
        end

        it 'is false when the user cannot create project secrets' do
          allow(helper).to receive(:can?).with(anything, :create_project_secrets, project).and_return(false)

          expect(subject[:can_create_secret_from_leaked_token]).to eq('false')
        end
      end

      context 'with a non-secret-detection vulnerability' do
        before do
          allow(vulnerability).to receive(:report_type).and_return('sast')
        end

        it 'is false without checking the secrets permission' do
          expect(helper).not_to receive(:can?).with(anything, :create_project_secrets, anything)

          expect(subject[:can_create_secret_from_leaked_token]).to eq('false')
        end
      end
    end

    context 'with duo_agent_platform_available' do
      context 'when duo_agent_platform is not available' do
        before do
          allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(project).and_return(false)
        end

        it 'sets duo_agent_platform_available to false' do
          expect(subject[:duo_agent_platform_available]).to eq('false')
        end
      end

      context 'when duo_agent_platform is available' do
        before do
          allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(project).and_return(true)
        end

        it 'sets duo_agent_platform_available to true' do
          expect(subject[:duo_agent_platform_available]).to eq('true')
        end

        it 'returns false when root_ancestor is nil' do
          allow(project).to receive(:root_ancestor).and_return(nil)

          expect(subject[:experiment_features_enabled]).to eq('false')
        end
      end
    end
  end

  describe '#vulnerability_details' do
    before do
      allow(helper).to receive(:can?).and_return(true)
    end

    subject(:vulnerability_details) { helper.vulnerability_details(vulnerability, pipeline, []) }

    describe '[:archival_information]' do
      let(:expected_archival_date) { Time.zone.now.beginning_of_month }

      subject { vulnerability_details[:archival_information] }

      before do
        allow(vulnerability).to receive_messages(
          about_to_be_archived?: about_to_be_archived?,
          expected_to_be_archived_on: expected_archival_date
        )
      end

      context 'when the vulnerability is about to be archived' do
        let(:about_to_be_archived?) { true }

        it { is_expected.to match(about_to_be_archived: true, expected_to_be_archived_on: expected_archival_date) }
      end

      context 'when the vulnerability is not about to be archived' do
        let(:about_to_be_archived?) { false }

        it { is_expected.to match(about_to_be_archived: false, expected_to_be_archived_on: expected_archival_date) }
      end
    end

    describe '[:can_modify_related_issues]' do
      let_it_be_with_reload(:vulnerability) do
        create(:vulnerability, title: "My vulnerability", project: project, vulnerability_finding: finding,
          findings: [finding], author: vulnerability_author, cvss: cvss_data)
      end

      context 'with security dashboard feature enabled' do
        before do
          stub_licensed_features(security_dashboard: true)
        end

        context 'when user can manage related issues' do
          before do
            project.add_maintainer(user)
          end

          it { is_expected.to include(can_modify_related_issues: true) }
        end

        context 'when user cannot manage related issues' do
          it { is_expected.to include(can_modify_related_issues: false) }
        end
      end

      context 'with security dashboard feature disabled' do
        before do
          stub_licensed_features(security_dashboard: false)
          project.add_developer(user)
        end

        it { is_expected.to include(can_modify_related_issues: false) }
      end
    end

    describe '[:can_admin]' do
      let_it_be_with_reload(:vulnerability) do
        create(:vulnerability, title: "My vulnerability", project: project, vulnerability_finding: finding,
          findings: [finding], author: vulnerability_author, cvss: cvss_data)
      end

      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'when user can admin vulnerabilities' do
        before do
          project.add_maintainer(user)
        end

        it { is_expected.to include(can_admin: true) }
      end

      context 'when user can not admin vulnerabilities' do
        it { is_expected.to include(can_admin: false) }
      end
    end

    describe 'status action permissions' do
      let_it_be_with_reload(:vulnerability) do
        create(:vulnerability, title: "My vulnerability", project: project, vulnerability_finding: finding,
          findings: [finding], author: vulnerability_author, cvss: cvss_data)
      end

      before do
        stub_licensed_features(security_dashboard: true, custom_roles: true)
      end

      context 'when user is a maintainer' do
        before do
          project.add_maintainer(user)
        end

        it 'allows every status action' do
          is_expected.to include(can_confirm_vulnerability: true, can_resolve_vulnerability: true,
            can_revert_vulnerability: true, can_dismiss_vulnerability: true)
        end
      end

      context 'when user has a custom role that can only dismiss' do
        let_it_be(:group) { create(:group) }
        let_it_be(:vulnerability) { create(:vulnerability, :with_finding, project: create(:project, :repository, group: group)) }

        before do
          role = create(:member_role, :guest, :dismiss_vulnerability, namespace: group, read_vulnerability: true)
          create(:group_member, :guest, member_role: role, user: user, source: group)
        end

        it 'allows only dismissing' do
          is_expected.to include(can_admin: false, can_dismiss_vulnerability: true, can_confirm_vulnerability: false,
            can_resolve_vulnerability: false, can_revert_vulnerability: false)
        end
      end

      context 'when user has no role' do
        it 'allows no status action' do
          is_expected.to include(can_confirm_vulnerability: false, can_resolve_vulnerability: false,
            can_revert_vulnerability: false, can_dismiss_vulnerability: false)
        end
      end
    end

    describe '[:can_create_security_ai_flow_feedback]' do
      before do
        stub_licensed_features(security_dashboard: true)
        allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(project).and_return(true)
      end

      context 'when user can create security AI flow feedback' do
        before do
          project.add_developer(user)
        end

        it { is_expected.to include(can_create_security_ai_flow_feedback: true) }
      end

      context 'when user can not create security AI flow feedback' do
        it { is_expected.to include(can_create_security_ai_flow_feedback: false) }
      end
    end

    describe '[:can_update_vulnerability_severity]' do
      let_it_be_with_reload(:vulnerability) do
        create(:vulnerability, title: "My vulnerability", project: project, vulnerability_finding: finding,
          findings: [finding], author: vulnerability_author, cvss: cvss_data)
      end

      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'when user can update the severity' do
        before do
          project.add_maintainer(user)
        end

        it { is_expected.to include(can_update_vulnerability_severity: true) }
      end

      context 'when user can not update the severity' do
        it { is_expected.to include(can_update_vulnerability_severity: false) }
      end
    end

    describe '[:ascp_component]' do
      subject(:ascp_component) { vulnerability_details[:ascp_component] }

      before_all do
        project.add_developer(user)
      end

      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'when the finding has no linked ASCP component' do
        it { is_expected.to be_nil }
      end

      context 'when the finding has a linked ASCP component' do
        let_it_be(:component) { create(:security_ascp_component, project: project) }

        before_all do
          create(:vulnerability_finding_ascp_component_link,
            project: project,
            vulnerability_finding: finding,
            ascp_component: component)
        end

        it 'returns the component without a security context' do
          is_expected.to eq(id: component.id, security_context: nil)
        end

        context 'when the component has a security context' do
          let!(:security_context) do
            create(:security_ascp_security_context, project: project, scan: component.scan, component: component)
          end

          it 'returns the security context fields the details page renders' do
            expect(ascp_component[:security_context]).to eq(
              id: security_context.id,
              authentication_model: security_context.authentication_model,
              authorization_model: security_context.authorization_model,
              data_sensitivity: security_context.data_sensitivity,
              security_boundary: security_context.security_boundary
            )
          end
        end

        context 'with security dashboard feature disabled' do
          before do
            stub_licensed_features(security_dashboard: false)
          end

          it { is_expected.to be_nil }
        end
      end
    end

    describe '[:tracked_ref]' do
      let_it_be(:tracked_branch) { create(:security_project_tracked_context, :tracked, project: project) }
      let_it_be(:tracked_tag) { create(:security_project_tracked_context, :tracked, :tag, project: project) }

      subject(:tracked_ref) { vulnerability_details[:tracked_ref] }

      before_all do
        project.add_developer(user)
      end

      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'when the vulnerability has no tracked ref' do
        before do
          vulnerability.vulnerability_read.update!(tracked_context: nil)
        end

        it { is_expected.to be_nil }
      end

      context 'when vulnerability_read is not present' do
        before do
          vulnerability.vulnerability_read.destroy!
          vulnerability.reload
        end

        it { is_expected.to be_nil }
      end

      context 'when the vulnerability is tracked on a branch' do
        before do
          vulnerability.vulnerability_read.update!(tracked_context: tracked_branch)
        end

        it 'returns the branch' do
          is_expected.to eq(id: tracked_branch.id, name: tracked_branch.context_name, ref_type: 'branch')
        end

        context 'with security dashboard feature disabled' do
          before do
            stub_licensed_features(security_dashboard: false)
          end

          it { is_expected.to be_nil }
        end

        context 'when the vulnerabilities_across_contexts feature flag is disabled' do
          before do
            stub_feature_flags(vulnerabilities_across_contexts: false)
          end

          it { is_expected.to be_nil }
        end

        context 'when the user cannot read tracked refs' do
          let_it_be(:reporter) { create(:user, reporter_of: project) }

          before do
            allow(helper).to receive(:current_user).and_return(reporter)
          end

          it { is_expected.to be_nil }
        end
      end

      context 'when the vulnerability is tracked on a tag' do
        before do
          vulnerability.vulnerability_read.update!(tracked_context: tracked_tag)
        end

        it 'returns the tag' do
          is_expected.to eq(id: tracked_tag.id, name: tracked_tag.context_name, ref_type: 'tag')
        end
      end
    end

    describe '[:due_date]' do
      subject { vulnerability_details[:due_date] }

      context 'when the finding has no due date' do
        it { is_expected.to be_nil }
      end

      context 'when the finding has a due date' do
        before do
          create(:vulnerability_finding_due_date, finding: finding, due_date: Date.new(2026, 11, 20))
        end

        it { is_expected.to eq(Date.new(2026, 11, 20)) }
      end
    end

    context 'when pipeline exists' do
      subject { helper.vulnerability_details(vulnerability, pipeline, []) }

      include_examples 'vulnerability properties'

      it 'returns expected pipeline data' do
        expect(subject[:pipeline]).to include(
          id: pipeline.id,
          created_at: pipeline.created_at.iso8601,
          url: be_present
        )
      end
    end

    context 'when pipeline is nil' do
      subject { helper.vulnerability_details(vulnerability, nil, []) }

      include_examples 'vulnerability properties'

      it 'returns no pipeline data' do
        expect(subject[:pipeline]).to be_nil
      end
    end

    context 'with dismissal descriptions' do
      let_it_be_with_reload(:vulnerability) do
        create(:vulnerability, title: "My vulnerability", project: project, vulnerability_finding: finding,
          findings: [finding], author: vulnerability_author, cvss: cvss_data)
      end

      let(:expected_descriptions) do
        {
          acceptable_risk: "The vulnerability is known, and has not been remediated or mitigated, but is considered to be an acceptable business risk.",
          false_positive: "An error in reporting in which a test result incorrectly indicates the presence of a vulnerability in a system when the vulnerability is not present.",
          mitigating_control: "A management, operational, or technical control (that is, safeguard or countermeasure) employed by an organization that provides equivalent or comparable protection for an information system.",
          used_in_tests: "The finding is not a vulnerability because it is part of a test or is test data.",
          not_applicable: "The vulnerability is known, and has not been remediated or mitigated, but is considered to be in a part of the application that will not be updated."
        }
      end

      let(:translated_descriptions) do
        # Use dynamic translations via N_(...)
        expected_descriptions.values.map { |description| _(description) }
      end

      it 'includes translated dismissal descriptions' do
        Gitlab::I18n.with_locale(:zh_CN) do
          expect(subject[:dismissal_descriptions].keys).to eq(expected_descriptions.keys)
          expect(subject[:dismissal_descriptions].values).to eq(translated_descriptions)
        end
      end
    end

    describe '[:severity_override]' do
      let_it_be_with_reload(:vulnerability) do
        create(:vulnerability, title: "My vulnerability", project: project, vulnerability_finding: finding,
          findings: [finding], author: vulnerability_author, cvss: cvss_data)
      end

      subject(:severity_override) { vulnerability_details[:severity_override] }

      context 'when there is no severity override for the vulnerability' do
        it { is_expected.to be_nil }
      end

      context 'when there are severity overrides for the vulnerability' do
        let!(:author) { create(:user) }
        let!(:old_severity_override) do
          create(:vulnerability_severity_override, vulnerability: vulnerability, author: author)
        end

        let!(:most_recent_severity_override) do
          create(:vulnerability_severity_override, vulnerability: vulnerability, author: author)
        end

        it 'contains the information from the most recent severity override record' do
          expect(severity_override).to include(
            id: most_recent_severity_override.id,
            new_severity: 'critical',
            original_severity: 'low',
            author: {
              name: author.name,
              web_url: user_path(author)
            }
          )
          expect(severity_override[:created_at]).to be_present
        end
      end
    end

    describe 'ai_resolution_enabled' do
      subject(:ai_resolution_enabled) { vulnerability_details[:ai_resolution_enabled] }

      context 'when vulnerability_read is present' do
        let(:has_vulnerability_resolution) { true }

        before do
          vulnerability.vulnerability_read.update!(has_vulnerability_resolution: has_vulnerability_resolution)
        end

        it { is_expected.to be_truthy }

        context 'when has_vulnerability_resolution is false' do
          let(:has_vulnerability_resolution) { false }

          it { is_expected.to be_falsey }
        end
      end

      context 'when vulnerability_read is not present' do
        before do
          vulnerability.vulnerability_read.destroy!
          vulnerability.reload
        end

        it { is_expected.to be_nil }
      end
    end
  end

  describe '#create_jira_issue_url_for' do
    subject { helper.create_jira_issue_url_for(vulnerability) }

    let(:jira_integration) { double('Integrations::Jira', new_issue_url_with_predefined_fields: 'https://jira.example.com/new') }

    before do
      allow(helper).to receive(:can?).and_return(true)
      allow(vulnerability.project).to receive(:jira_integration).and_return(jira_integration)
    end

    context 'with jira vulnerabilities integration enabled' do
      before do
        allow(jira_integration).to receive(:configured_to_create_issues_from_vulnerabilities?).and_return(true)
      end

      context 'when the given object is a vulnerability' do
        let(:expected_jira_issue_description) do
          <<-JIRA.strip_heredoc
            Issue created from vulnerability [#{vulnerability.id}|http://localhost/#{project.full_path}/-/security/vulnerabilities/#{vulnerability.id}]

            h3. Description:

            Description of My vulnerability

            * Severity: high
            * Location: [maven/src/main/java/com/gitlab/security_products/tests/App.java:29|http://localhost/#{project.full_path}/-/blob/b83d6e391c22777fca1ed3012fce84f633d7fed0/maven/src/main/java/com/gitlab/security_products/tests/App.java#L29]

            #### Evidence

            * Method: `GET`
            * URL: http://goat:8080/WebGoat/logout

            ##### Request:

            ```
            Accept : */*
            ```

            ##### Response:

            ```
            Content-Length : 0
            ```

            ### Solution:

            See vulnerability [#{vulnerability.id}|http://localhost/#{project.full_path}/-/security/vulnerabilities/#{vulnerability.id}] for any Solution details.

            h3. Identifiers:

            * [CVE-2021-44228|http://cve.mitre.org/cgi-bin/cvename.cgi?name=2018-1234]

            h3. Links:

            * [Cipher does not check for integrity first?|https://crypto.stackexchange.com/questions/31428/pbewithmd5anddes-cipher-does-not-check-for-integrity-first]


            h3. Scanner:

            * Name: Find Security Bugs
          JIRA
        end

        it 'delegates rendering URL to Integrations::Jira' do
          expect(jira_integration).to receive(:new_issue_url_with_predefined_fields).with("Investigate vulnerability: #{vulnerability.title}", expected_jira_issue_description)

          subject
        end

        context 'when scan property is empty' do
          before do
            vulnerability.finding.scan = nil
          end

          it 'renders description using dedicated template without raising error' do
            expect(jira_integration).to receive(:new_issue_url_with_predefined_fields).with("Investigate vulnerability: #{vulnerability.title}", expected_jira_issue_description)

            subject
          end
        end
      end

      context 'when the given object is an unpersisted finding' do
        let(:vulnerability) { build(:vulnerabilities_finding, :with_remediation, project: project) }
        let(:expected_jira_issue_description) do
          <<~TEXT
            h3. Description:

            The cipher does not provide data integrity update 1

            * Severity: high
            * Location: [maven/src/main/java/com/gitlab/security_products/tests/App.java:29|maven/src/main/java/com/gitlab/security_products/tests/App.java:29]


            h3. Links:

            * [Cipher does not check for integrity first?|https://crypto.stackexchange.com/questions/31428/pbewithmd5anddes-cipher-does-not-check-for-integrity-first]


            h3. Scanner:

            * Name: Find Security Bugs
          TEXT
        end

        it 'delegates rendering URL to Integrations::Jira' do
          expect(jira_integration).to receive(:new_issue_url_with_predefined_fields).with("Investigate vulnerability: #{vulnerability.name}", expected_jira_issue_description)

          subject
        end
      end

      context 'when the given object is a Security::Finding' do
        let(:pipeline) { create(:ci_pipeline, project: project) }
        let(:scan) { create(:security_scan, pipeline: pipeline, project: project) }
        let(:vulnerability) { create(:security_finding, :with_finding_data, scan: scan) }
        let(:expected_jira_issue_description) do
          <<~TEXT
            h3. Description:

            The cipher does not provide data integrity update 1

            * Severity: critical

            h3. Identifiers:

            * find_sec_bugs_type-PREDICTABLE_RANDOM
            * [CWE-259|https://cwe.mitre.org/data/definitions/259.html]

            h3. Links:

            * [Cipher does not check for integrity first?|https://crypto.stackexchange.com/questions/31428/pbewithmd5anddes-cipher-does-not-check-for-integrity-first]


            h3. Scanner:

            * Name: Find Security Bugs
            * Type: dast
          TEXT
        end

        it 'delegates rendering URL to Integrations::Jira' do
          expect(jira_integration).to receive(:new_issue_url_with_predefined_fields).with("Investigate vulnerability: #{vulnerability.name}", expected_jira_issue_description)

          subject
        end
      end
    end

    context 'with jira vulnerabilities integration disabled' do
      before do
        allow(jira_integration).to receive(:configured_to_create_issues_from_vulnerabilities?).and_return(false)
      end

      it { is_expected.to be_nil }
    end
  end

  describe '#vulnerability_finding_data' do
    subject { helper.vulnerability_finding_data(vulnerability) }

    it 'returns finding information' do
      expect(subject.to_h).to match(
        description: finding.description,
        description_html: match(%r{p data-sourcepos.*?</p}),
        identifiers: kind_of(Array),
        issue_feedback: anything,
        links: finding.links,
        location: finding.location,
        name: finding.name,
        merge_request_feedback: anything,
        project: kind_of(Grape::Entity::Exposure::NestingExposure::OutputBuilder),
        remediations: finding.remediations,
        solution: kind_of(String),
        solution_html: match(%r{p data-sourcepos.*?</p}),
        evidence: kind_of(String),
        scanner: kind_of(Grape::Entity::Exposure::NestingExposure::OutputBuilder),
        request: kind_of(Grape::Entity::Exposure::NestingExposure::OutputBuilder),
        response: kind_of(Grape::Entity::Exposure::NestingExposure::OutputBuilder),
        evidence_source: anything,
        assets: kind_of(Array),
        supporting_messages: kind_of(Array),
        uuid: kind_of(String),
        details: kind_of(Hash),
        dismissal_feedback: anything,
        state_transitions: kind_of(Array),
        issue_links: kind_of(Array),
        merge_request_links: kind_of(Array),
        ai_explanation_available: finding.ai_explanation_available?,
        ai_resolution_available: finding.ai_resolution_available?,
        belongs_to_public_project: vulnerability.project.public?,
        cve_enrichment: {
          epss_score: cve_enrichment_object.epss_score,
          is_known_exploit: cve_enrichment_object.is_known_exploit
        },
        cvss: [
          {
            overall_score: 5.5,
            version: 4.0
          },
          {
            overall_score: 9.8,
            version: 3.1
          }
        ],
        validity_checks_enabled: be_in([true, false]),
        latest_flag: nil,
        secret_redacted: false
      )

      expect(subject[:location]['blob_path']).to match(kind_of(String))
    end

    describe '[:secret_redacted]' do
      subject { helper.vulnerability_finding_data(vulnerability)[:secret_redacted] }

      context 'without representation information' do
        it { is_expected.to be(false) }
      end

      context 'when the representation information marks it as removed from code' do
        before do
          create(:vulnerability_representation_information, vulnerability: vulnerability, project: project,
            removed_from_code: true)
          vulnerability.reload
        end

        it { is_expected.to be(false) }

        context 'when the finding is a secret detection finding' do
          before do
            finding.update!(report_type: :secret_detection)
          end

          it { is_expected.to be(true) }
        end
      end
    end

    context 'when no vulnerability flags exist' do
      it 'sets latest_flag to nil' do
        expect(subject[:latest_flag]).to be_nil
      end
    end

    context 'when latest_flag is present' do
      before_all do
        create(:vulnerabilities_flag, finding: finding, status: :detected_as_fp, confidence_score: 0.8, origin: 'ai_sast_fp_detection')
      end

      it 'serializes status as UPPER_SNAKE_CASE string' do
        flag = subject[:latest_flag]
        expect(flag).to be_a(Hash)
        expect(flag[:status]).to eq('DETECTED_AS_FP')
        expect(flag[:origin]).to eq('ai_sast_fp_detection')
        expect(flag[:confidence_score]).to eq(0.8)
        expect(flag).to have_key(:description)
      end

      context 'when flag status is nil' do
        before do
          allow_next_found_instance_of(Vulnerabilities::Flag) do |flag|
            allow(flag).to receive(:status).and_return(nil)
          end
        end

        it 'returns nil for status' do
          flag = subject[:latest_flag]
          expect(flag[:status]).to be_nil
        end
      end
    end

    context 'when a vulnerability created from a merge request finding was merged' do
      let_it_be_with_refind(:merge_request_finding) do
        create(:vulnerabilities_finding, :with_pipeline, project: project,
          project_tracked_context: create(:security_project_tracked_context, :untracked, project: project))
      end

      # The copy in the target branch's context, which ingestion moved the vulnerability onto.
      let_it_be_with_refind(:target_branch_finding) do
        create(:vulnerabilities_finding, :with_pipeline, project: project,
          project_tracked_context: create(:security_project_tracked_context, :default, project: project))
      end

      let(:vulnerability) do
        create(:vulnerability, project: project, author: vulnerability_author,
          vulnerability_finding: target_branch_finding, findings: [merge_request_finding, target_branch_finding])
      end

      before do
        stub_licensed_features(sast_fp_reduction: true)

        create(:vulnerabilities_flag, finding: merge_request_finding, origin: 'ai_sast_fp_detection',
          status: :detected_as_fp, updated_at: 1.hour.ago)
      end

      it 'ignores the verdict on the merge request finding' do
        expect(subject[:latest_flag]).to be_nil
        expect(subject[:false_positive]).to be(false)
      end

      context 'when the target branch finding has a flag too' do
        let!(:target_branch_flag) do
          create(:vulnerabilities_flag, finding: target_branch_finding, origin: 'ai_sast_fp_detection',
            updated_at: 2.days.ago)
        end

        it 'shows the verdict on the target branch finding, even when the other is newer' do
          expect(subject[:latest_flag][:id]).to eq(target_branch_flag.id)
        end
      end
    end

    context 'when validity_checks_enabled is false' do
      before do
        allow(finding.project.security_setting).to receive(:validity_checks_enabled).and_return(false)
      end

      it 'does not include finding_token_status' do
        expect(subject).not_to have_key(:finding_token_status)
      end

      it 'sets validity_checks_enabled to false' do
        expect(subject[:validity_checks_enabled]).to be(false)
      end
    end

    context 'when there is no CVE enrichment' do
      before do
        allow(finding).to receive(:cve_enrichment).and_return(nil)
      end

      it 'returns nil for cve_enrichment' do
        expect(subject[:cve_enrichment]).to be_nil
      end
    end

    context 'when there is no CVSS data' do
      let(:cvss_data) { [] }

      it 'returns an empty array for cvss' do
        expect(subject[:cvss]).to eq([])
      end
    end

    context 'when cvss vector is invalid' do
      let(:cvss_data) do
        [
          {
            'vendor' => 'GitLab',
            'vector' => 'foo'
          }
        ]
      end

      it 'skips the invalid item' do
        expect(subject[:cvss]).to eq([])
      end
    end

    context 'when there is no file' do
      before do
        vulnerability.finding.location['file'] = nil
        vulnerability.finding.location.delete('blob_path')
      end

      it 'does not have a blob_path if there is no file' do
        expect(subject[:location]).not_to have_key('blob_path')
      end
    end

    context 'with existing vulnerability_state_transition, issue link and merge request link' do
      let_it_be(:feedback) { create(:vulnerability_feedback, :comment, :dismissal, project: project, pipeline: pipeline, finding_uuid: finding.uuid) }
      let_it_be(:issue) { create(:issue, project: project) }
      let!(:vulnerability_state_transition) { create(:vulnerability_state_transition, vulnerability: vulnerability, to_state: :dismissed, comment: "Dismissal Comment", dismissal_reason: :false_positive) }
      let!(:vulnerabilities_issue_link) { create(:vulnerabilities_issue_link, vulnerability: vulnerability, issue: issue) }
      let!(:vulnerabilities_merge_request_link) { create(:vulnerabilities_merge_request_link, vulnerability: vulnerability, merge_request: merge_request) }

      it 'returns finding link associations', :aggregate_failures do
        expect(subject[:state_transitions].first[:comment]).to eq vulnerability_state_transition.comment
        expect(subject[:issue_links].first[:issue_iid]).to eq vulnerabilities_issue_link.issue.iid
        expect(subject[:merge_request_links].first[:merge_request_iid]).to eq vulnerabilities_merge_request_link.merge_request.iid
      end

      # Deprecated information is still returned but should not be used.
      it 'returns dismissal feedback information', :aggregate_failures do
        dismissal_feedback = subject[:dismissal_feedback]
        expect(dismissal_feedback[:dismissal_reason]).to eq(feedback.dismissal_reason)
        expect(dismissal_feedback[:comment_details][:comment]).to eq(feedback.comment)
      end
    end

    context 'with markdown field for description' do
      context 'when vulnerability has no description and finding has description' do
        before do
          vulnerability.description = nil
          vulnerability.finding.description = '# Finding'
        end

        it 'returns finding information' do
          rendered_markdown = '<h1 id="user-content-finding" data-sourcepos="1:1-1:9" dir="auto">Finding<a href="#finding" aria-label="Link to heading \'Finding\'" data-heading-content="Finding" class="anchor"></a></h1>'

          expect(subject[:description_html]).to eq(rendered_markdown)
        end
      end

      context 'when vulnerability has description and finding has description' do
        before do
          vulnerability.description = '# Vulnerability'
          vulnerability.finding.description = '# Finding'
        end

        it 'returns finding information' do
          rendered_markdown = '<h1 id="user-content-vulnerability" data-sourcepos="1:1-1:15" dir="auto">Vulnerability<a href="#vulnerability" aria-label="Link to heading \'Vulnerability\'" data-heading-content="Vulnerability" class="anchor"></a></h1>'

          expect(subject[:description_html]).to eq(rendered_markdown)
        end
      end
    end

    context 'when validity checks is disabled for the project' do
      before do
        project.security_setting.update!(validity_checks_enabled: false)
      end

      it 'does not include finding_token_status in the result' do
        expect(subject).not_to include(:finding_token_status)
      end
    end

    context 'when validity checks is enabled for the project' do
      before do
        project.security_setting.update!(validity_checks_enabled: true)
      end

      it 'returns finding token status and validity_checks_enabled' do
        expect(subject[:finding_token_status]).to eq(finding.finding_token_status)
        expect(subject[:validity_checks_enabled]).to eq(finding.project.security_setting&.validity_checks_enabled)
      end
    end

    context 'when finding has no project' do
      before do
        finding_project = finding.project
        allow(finding).to receive(:project).and_return(finding_project)
        allow(finding_project).to receive(:security_setting).and_return(nil)
      end

      it 'sets validity_checks_enabled to false and excludes finding_token_status' do
        expect(subject[:validity_checks_enabled]).to be(false)
        expect(subject).not_to include(:finding_token_status)
      end
    end
  end

  describe '#vulnerability_scan_data?' do
    let(:vulnerability) { build_stubbed(:vulnerability) }

    subject { helper.vulnerability_scan_data?(vulnerability) }

    context 'when scanner is present' do
      before do
        allow(vulnerability).to receive(:scanner).and_return(true)
      end

      it { is_expected.to be_truthy }
    end

    context 'when scan is present' do
      before do
        allow(vulnerability).to receive_messages(scanner: false, scan: true)
      end

      it { is_expected.to be_truthy }
    end

    context 'when neither scan nor scanner is present' do
      before do
        allow(vulnerability).to receive_messages(scanner: false, scan: false)
      end

      it { is_expected.to be_falsey }
    end
  end

  describe '#vulnerability_representation_information' do
    subject { helper.format_vulnerability_representation_information(vulnerability.representation_information) }

    context 'when there is no vulnerability representation information' do
      before do
        vulnerability.representation_information = nil
      end

      it { is_expected.to be_nil }
    end

    context 'when the vulnerability has representation information' do
      before do
        vulnerability.representation_information = create(:vulnerability_representation_information, vulnerability: vulnerability, project: project, resolved_in_commit_sha: 'abc123def456', created_at: Date.yesterday)
      end

      it 'returns and formats the representation information' do
        expect(subject[:resolved_in_commit_sha]).to eq('abc123def456')
        expect(subject[:resolved_in_commit_sha_link]).to match(%r{/namespace\d+/project-\d+/-/commit/abc123def456})
        expect(subject[:created_at]).to eq(Date.yesterday)
      end
    end

    context 'when the vulnerability has representation information but resolved_in_commit_sha is nil' do
      before do
        vulnerability.representation_information = create(:vulnerability_representation_information, vulnerability: vulnerability, project: project, resolved_in_commit_sha: nil, created_at: Date.yesterday)
      end

      it 'returns the representation information with nil values' do
        expect(subject[:resolved_in_commit_sha]).to be_nil
        expect(subject[:resolved_in_commit_sha_link]).to be_nil
        expect(subject[:created_at]).to eq(Date.yesterday)
      end
    end
  end

  describe '#serialize_policy_dismissals' do
    let_it_be(:security_orchestration_policy_configuration) do
      create(:security_orchestration_policy_configuration, project: project)
    end

    let_it_be(:security_policy) do
      create(:security_policy, security_orchestration_policy_configuration: security_orchestration_policy_configuration)
    end

    let_it_be(:policy_dismissal) do
      create(:policy_dismissal,
        project: project,
        merge_request: merge_request,
        security_policy: security_policy,
        user: user,
        dismissal_types: [0, 1],
        comment: 'Test dismissal comment')
    end

    subject { helper.serialize_policy_dismissals([policy_dismissal]) }

    it 'serializes policy dismissals using the serializer' do
      expect(subject).to be_an(Array)
      expect(subject.first).to include(
        id: policy_dismissal.id,
        comment: 'Test dismissal comment',
        dismissal_types: ['Policy false positive', 'Scanner false positive']
      )
    end

    context 'when policy_dismissals is nil' do
      subject { helper.serialize_policy_dismissals(nil) }

      it 'returns empty array' do
        expect(subject).to eq([])
      end
    end

    context 'when policy_dismissals is empty' do
      subject { helper.serialize_policy_dismissals([]) }

      it 'returns empty array' do
        expect(subject).to eq([])
      end
    end
  end

  describe '#vulnerabilities_exportable_link' do
    using RSpec::Parameterized::TableSyntax

    let_it_be(:url_builder) { Gitlab::UrlBuilder.instance }

    subject(:exportable_link) { helper.vulnerabilities_exportable_link(export) }

    context 'when exportable is a project' do
      let(:project) { build_stubbed(:project) }
      let(:export) { build_stubbed(:vulnerability_export, project: project) }

      it { is_expected.to eq("<a href=\"#{url_builder.project_url(project)}\">#{project.full_name}</a>") }
    end

    context 'when exportable is a group' do
      let(:group) { build_stubbed(:group) }
      let(:export) { build_stubbed(:vulnerability_export, group: group, project: nil) }

      it { is_expected.to eq("<a href=\"#{url_builder.group_canonical_url(group)}\">#{group.full_name}</a>") }
    end

    context 'when exportable is an instance security dashboard' do
      let(:user) { build_stubbed(:user) }
      let(:export) { build_stubbed(:vulnerability_export, group: nil, project: nil, author: user) }

      it 'links to the security dashboard with personal dashboard text', :aggregate_failures do
        expect(export.exportable).to be_an(InstanceSecurityDashboard)
        is_expected.to eq(
          "<a href=\"#{helper.security_dashboard_url}\">#{s_('Vulnerabilities|Your personal dashboard')}</a>"
        )
      end
    end
  end
end

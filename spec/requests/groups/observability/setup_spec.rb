# frozen_string_literal: true

require 'spec_helper'

RSpec.describe "Groups::Observability::Setup", feature_category: :observability do
  let_it_be(:group) { create(:group, :public) }
  let_it_be(:user) { create(:user, developer_of: group) }

  before do
    sign_in(user)
  end

  describe "GET /show" do
    subject(:get_setup_page) { get group_observability_setup_path(group, params) }

    let(:params) { {} }

    include_examples 'observability requires feature flag'

    context 'when feature flag is enabled' do
      before do
        stub_feature_flags(observability_sass_features: group)
      end

      it "returns http success and renders show template" do
        get_setup_page

        aggregate_failures do
          expect(response).to have_gitlab_http_status(:success)
          expect(response).to render_template(:show)
        end
      end

      it 'tracks the visit_observability_setup_page internal event', :clean_gitlab_redis_shared_state do
        expect { get_setup_page }
          .to trigger_internal_events('visit_observability_setup_page')
          .with(user: user, namespace: group, additional_properties: { label: 'group' },
            category: 'Groups::Observability::SetupController')
          .and increment_usage_metrics(
            'redis_hll_counters.count_distinct_user_id_from_visit_observability_setup_page_monthly',
            'redis_hll_counters.count_distinct_user_id_from_visit_observability_setup_page_weekly'
          )
      end

      context 'when group already has observability settings' do
        let_it_be_with_reload(:o11y_setting) do
          create(:observability_group_o11y_setting,
            group: group,
            o11y_otel_url: 'https://otel.example.com:14318',
            created_at: 10.minutes.ago)
        end

        it 'returns early without building a new setting' do
          get_setup_page
          expect(response).to have_gitlab_http_status(:success)
          expect(assigns(:group).observability_group_o11y_setting.persisted?).to be_truthy
        end

        context 'when otel endpoint is not configured' do
          before do
            o11y_setting.update_column(:o11y_otel_url, nil)
          end

          it 'does not render quick-start or test curl commands and displays configuration requirement' do
            get_setup_page

            aggregate_failures do
              expect(response.body).not_to include('id="js-observability-quick-start"')
              expect(response.body).not_to include('Test your endpoints')
              expect(response.body).to include('An administrator must configure the OTel URL override')
            end
          end
        end

        describe 'hero section' do
          let_it_be(:owner) { create(:user) }

          before_all do
            group.add_owner(owner)
          end

          before do
            sign_in(owner)
          end

          context 'when no CI/CD export variable is set and no pipelines have run' do
            it 'renders the "Enable CI/CD observability" state' do
              get_setup_page

              aggregate_failures do
                expect(response.body).to include('Enable CI/CD observability')
                expect(response.body).to include('Open CI/CD settings')
              end
            end
          end

          context 'when CI/CD export variable is set but no pipelines have finished' do
            before do
              create(:ci_group_variable, group: group, key: 'GITLAB_OBSERVABILITY_EXPORT', value: 'metrics,logs,traces')
            end

            it 'renders the "Ready to collect telemetry" state' do
              get_setup_page

              aggregate_failures do
                expect(response.body).to include('Ready to collect telemetry')
                expect(response.body).to include('View CI/CD settings')
              end
            end
          end

          context 'when pipelines have finished since setup' do
            before do
              finder = instance_double(
                Observability::PipelinesSinceSetupExist,
                execute: true
              )
              allow(Observability::PipelinesSinceSetupExist)
                .to receive(:new).and_return(finder)
            end

            it 'renders the "pipelines are sending telemetry" state' do
              get_setup_page

              aggregate_failures do
                expect(response.body).to include('Your CI/CD pipelines are sending telemetry')
                expect(response.body).to include('Explore your data')
                expect(response.body).to include(group_observability_path(group, 'dashboard'))
              end
            end
          end
        end

        context 'when pipeline existence check times out' do
          before do
            allow_next_instance_of(Observability::PipelinesSinceSetupExist) do |service|
              allow(service).to receive(:execute).and_raise(ActiveRecord::QueryCanceled)
            end
          end

          it 'logs the error and falls back to false' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              an_instance_of(ActiveRecord::QueryCanceled), group_id: group.id
            )

            get_setup_page

            aggregate_failures do
              expect(response).to have_gitlab_http_status(:success)
              expect(assigns(:has_pipelines_since_setup)).to be(false)
            end
          end
        end

        describe 'page layout and section order' do
          it 'renders the connect your application section before endpoint details' do
            get_setup_page

            body = response.body
            instrument_pos = body.index('Connect your application')
            endpoints_pos  = body.index('Endpoint details')

            aggregate_failures do
              expect(instrument_pos).to be_present,
                'expected "Connect your application" section to be present'
              expect(endpoints_pos).to be_present, 'expected "Endpoint details" section to be present'
              expect(instrument_pos).to be < endpoints_pos,
                '"Connect your application" section should appear before endpoint details'
            end
          end

          it 'renders OpenTelemetry language setup guides' do
            get_setup_page

            aggregate_failures do
              expect(response.body).to include('Ruby')
              expect(response.body).to include('Go')
              expect(response.body).to include('Python')
              expect(response.body).to include('Node.js')
              expect(response.body).to include('Java')
              expect(response.body).to include('.NET')
            end
          end

          it 'renders CI/CD export settings before test endpoints section' do
            get_setup_page

            body = response.body
            cicd_pos    = body.index('CI/CD export settings')
            testing_pos = body.index('Test your endpoints')

            aggregate_failures do
              expect(cicd_pos).to be_present, 'expected CI/CD export settings section to be present'
              expect(testing_pos).to be_present, 'expected "Test your endpoints" section to be present'
              expect(cicd_pos).to be < testing_pos,
                'CI/CD export settings should appear before "Test your endpoints"'
            end
          end

          it 'collapses advanced configuration under "Non-TLS endpoints and advanced configuration"' do
            get_setup_page

            aggregate_failures do
              expect(response.body).to include('Non-TLS endpoints and advanced configuration')
              expect(response.body).to include('Firewall configuration')
            end
          end

          it 'renders the MCP server section with the MCP endpoint on GitLab.com' do
            allow(Gitlab).to receive(:com?).and_return(true)
            allow(Observability::GroupO11ySetting).to receive(:hosted_service?).and_return(true)
            o11y_setting.update!(o11y_service_url: "https://#{group.id}.gitlab-o11y.com")

            get_setup_page

            setting = group.observability_group_o11y_setting

            aggregate_failures do
              expect(response.body).to include('MCP server')
              expect(response.body).to include(setting.o11y_mcp_url)
              expect(response.body).to include('MCP server documentation')
            end
          end

          it 'does not render the MCP server section when not on GitLab.com' do
            allow(Gitlab).to receive(:com?).and_return(false)

            get_setup_page

            expect(response.body).not_to include('MCP server documentation')
          end

          it 'renders endpoint details before the CI/CD export settings' do
            get_setup_page

            body = response.body
            endpoints_pos = body.index('Endpoint details')
            cicd_pos      = body.index('CI/CD export settings')

            expect(endpoints_pos).to be < cicd_pos,
              'Endpoint details should appear before CI/CD export settings'
          end

          it 'renders the curl test command with single-backslash continuations and a single-line copy value' do
            get_setup_page

            doc = Nokogiri::HTML(response.body)
            displayed = doc.at_css('pre code').text
            copy_text = doc.at_css('button[title="Copy curl command"]')['data-clipboard-text']
            endpoint = o11y_setting.otel_https_endpoint

            aggregate_failures do
              expect(displayed).to include("#{endpoint}/v1/traces \\\n")
              expect(displayed).not_to include('\\\\')
              expect(copy_text).to start_with(
                "curl -X POST #{endpoint}/v1/traces -H 'Content-Type: application/json' -d '{\"resourceSpans\":"
              )
              expect(copy_text).not_to include('\\')
            end
          end
        end
      end

      context 'when group does not have observability settings' do
        context 'when provisioning parameter is true' do
          let(:params) { { provisioning: 'true' } }

          before do
            allow(Gitlab).to receive(:com?).and_return(true)
            allow(Observability::GroupO11ySetting).to receive(:hosted_service?).and_return(true)
          end

          it 'builds observability setting with group id as service name and displays provisioning message' do
            get_setup_page

            aggregate_failures do
              expect(assigns(:group).observability_group_o11y_setting).to be_present
              expect(assigns(:group).observability_group_o11y_setting.o11y_service_name).to eq(group.id)
              expect(assigns(:group).observability_group_o11y_setting.new_record?).to be_truthy
              expect(response.body).to include('Your endpoints are being provisioned')
            end
          end
        end

        context 'when provisioning on a self-managed instance' do
          let(:params) { { provisioning: 'true' } }

          before do
            allow(Observability::GroupO11ySetting).to receive(:hosted_service?).and_return(false)
          end

          it 'does not offer GitLab.com endpoints and displays administrator message' do
            get_setup_page

            aggregate_failures do
              expect(assigns(:group).observability_group_o11y_setting.o11y_otel_url).to be_nil
              expect(response.body).not_to include('gitlab-o11y.com')
              expect(response.body).not_to include('Your endpoints are being provisioned')
              expect(response.body).to include('An administrator must configure the OTel URL override')
            end
          end
        end

        context 'when provisioning parameter is false or not provided' do
          it 'does not build observability setting' do
            get_setup_page

            expect(assigns(:group).observability_group_o11y_setting).to be_nil
          end
        end

        context 'when on GitLab.com' do
          before do
            allow(Gitlab).to receive(:com?).and_return(true)
          end

          it 'renders the Enable Observability button' do
            get_setup_page

            enable_button = Nokogiri::HTML(response.body)
              .at_css("a[data-method='post'][href='#{group_observability_access_requests_path(group)}']")

            expect(enable_button).to be_present
          end
        end

        context 'when not on GitLab.com' do
          before do
            allow(Gitlab).to receive(:com?).and_return(false)
          end

          it 'renders the administrator message instead of the button' do
            get_setup_page

            expect(response.body)
              .to include('please ask your <strong>GitLab administrator</strong> ' \
                'to enable it for this group')
            expect(response.body).not_to include(group_observability_access_requests_path(group))
          end
        end
      end

      include_examples 'observability requires permissions'
    end

    context 'when the group is covered by a parent group setting' do
      subject(:get_setup_page) { get group_observability_setup_path(subgroup, params) }

      let_it_be(:parent_group) { create(:group, name: 'Covering parent') }
      let_it_be(:subgroup) { create(:group, parent: parent_group) }
      let_it_be(:parent_setting) do
        create(:observability_group_o11y_setting,
          group: parent_group,
          o11y_otel_url: 'https://otel.example.com:14318',
          o11y_mcp_url: 'https://mcp.example.com/mcp',
          created_at: 10.minutes.ago)
      end

      let(:body) { response.body }

      before_all do
        parent_group.add_developer(user)
      end

      before do
        stub_feature_flags(observability_sass_features: parent_group)
        allow(Gitlab).to receive(:com?).and_return(true)
      end

      it "shows the parent's setup details and names the parent, without an Enable button" do
        get_setup_page

        aggregate_failures do
          expect(response).to have_gitlab_http_status(:success)
          expect(body).to include(parent_setting.otel_https_endpoint)
          expect(body).to include(parent_setting.o11y_mcp_url)
          expect(Nokogiri::HTML(body).at_css('.gl-alert').text)
            .to include(format(
              s_('Observability|Observability is enabled for this group through %{group_name}. ' \
                'The setup details on this page come from %{group_name}.'),
              group_name: parent_group.full_name
            ))
          expect(body).not_to include(group_observability_access_requests_path(subgroup))
        end
      end

      it "checks pipelines in the subgroup against the parent's setting" do
        expect(Observability::PipelinesSinceSetupExist)
          .to receive(:new).with(subgroup, parent_setting).and_call_original

        get_setup_page
      end

      it "links to the subgroup's own portal and CI/CD settings" do
        subgroup_owner = create(:user)
        parent_group.add_developer(subgroup_owner)
        subgroup.add_owner(subgroup_owner)
        sign_in(subgroup_owner)

        allow_next_instance_of(Observability::PipelinesSinceSetupExist) do |service|
          allow(service).to receive(:execute).and_return(true)
        end

        get_setup_page

        aggregate_failures do
          expect(body).to include(group_observability_path(subgroup, 'dashboard'))
          expect(body).not_to include(group_observability_path(parent_group, 'dashboard'))
          expect(body).to include(group_settings_ci_cd_path(subgroup))
          expect(body).not_to include(group_settings_ci_cd_path(parent_group))
        end
      end

      context 'when the user is a member of the subgroup only' do
        let_it_be(:subgroup_member) { create(:user) }

        before_all do
          subgroup.add_developer(subgroup_member)
          create(:ci_group_variable, group: subgroup, key: 'GITLAB_OBSERVABILITY_EXPORT', value: 'metrics')
        end

        before do
          sign_in(subgroup_member)
        end

        it "names the parent and hides the parent's setup details" do
          expect(Observability::PipelinesSinceSetupExist).not_to receive(:new)

          get_setup_page

          aggregate_failures do
            expect(response).to have_gitlab_http_status(:success)
            expect(Nokogiri::HTML(body).at_css('.gl-alert').text)
              .to include(format(
                s_('Observability|Observability is enabled for this group through %{group_name}. ' \
                  'To view its data and setup details, you must have at least the Developer role for %{group_name}.'),
                group_name: parent_group.full_name
              ))
            expect(body).not_to include(parent_setting.otel_https_endpoint)
            expect(body).not_to include(parent_setting.o11y_mcp_url)
            expect(body).not_to include('GITLAB_OBSERVABILITY_EXPORT')
            expect(body).not_to include(group_observability_path(subgroup, 'dashboard'))
            expect(body).not_to include(group_observability_access_requests_path(subgroup))
          end
        end
      end

      context 'with GITLAB_OBSERVABILITY_EXPORT set on the parent' do
        before do
          create(:ci_group_variable, group: parent_group, key: 'GITLAB_OBSERVABILITY_EXPORT', value: 'traces')
        end

        it "shows the parent's value as inherited" do
          get_setup_page

          aggregate_failures do
            expect(body).to include('<code>traces</code>')
            expect(body).to include('inherits the')
          end
        end

        context 'when the subgroup sets its own value' do
          before do
            create(:ci_group_variable, group: subgroup, key: 'GITLAB_OBSERVABILITY_EXPORT', value: 'metrics,logs')
          end

          it "shows the subgroup's own value, not marked inherited" do
            get_setup_page

            aggregate_failures do
              expect(body).to include('<code>metrics,logs</code>')
              expect(body).not_to include('<code>traces</code>')
              expect(body).not_to include('inherits the')
            end
          end
        end
      end

      context 'when provisioning parameter is true' do
        let(:params) { { provisioning: 'true' } }

        it "does not build a placeholder setting and still shows the parent's details" do
          get_setup_page

          aggregate_failures do
            expect(assigns(:group).observability_group_o11y_setting).to be_nil
            expect(assigns(:setup_setting)).to eq(parent_setting)
            expect(body).to include(parent_setting.otel_https_endpoint)
          end
        end
      end
    end
  end
end

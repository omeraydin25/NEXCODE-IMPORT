# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApplicationHelper, feature_category: :geo_replication do
  include EE::GeoHelpers
  include Devise::Test::ControllerHelpers

  describe '#read_only_message', :geo do
    let(:default_maintenance_mode_message) { 'GitLab is undergoing maintenance' }

    context 'when not in a Geo secondary' do
      it 'returns a fallback message if database is readonly', :aggregate_failures do
        expect(Gitlab::Database).to receive(:read_only?).and_return(true)

        expect(helper.read_only_message).to match('You are on a read-only GitLab instance.')
      end

      it 'returns nil when database is not read_only' do
        expect(helper.read_only_message).to be_nil
      end

      context 'with maintenance mode' do
        context 'when enabled' do
          before do
            stub_maintenance_mode_setting(true)
          end

          it 'returns default message' do
            expect(helper.read_only_message).to match(default_maintenance_mode_message)
          end

          context 'with user set custom maintenance mode message' do
            before do
              stub_application_setting(maintenance_mode_message: custom_message)
            end

            let(:custom_message) { 'Maintenance window ends at 00:00.' }

            it 'returns the custom message' do
              expect(helper.read_only_message).to match(/#{custom_message}/)
            end

            context 'with XSS injection' do
              let(:custom_message) { 'Hi <script>alert("XSS")</script>' }

              it 'sanitizes the custom message' do
                expect(helper.read_only_message).to match(/Hi alert/)
                expect(helper.read_only_message).not_to match(/script/)
              end
            end
          end
        end

        context 'when disabled' do
          before do
            stub_maintenance_mode_setting(false)
          end

          it 'returns nil' do
            expect(helper.read_only_message).to be_nil
          end
        end
      end
    end

    context 'when in a Geo Secondary' do
      let_it_be(:geo_primary) { create(:geo_node, :primary) }

      before do
        stub_current_geo_node(build_stubbed(:geo_node))
      end

      context 'with maintenance mode' do
        context 'when enabled' do
          before do
            stub_maintenance_mode_setting(true)
          end

          it 'returns default message' do
            expect(helper.read_only_message).to match(default_maintenance_mode_message)
          end

          it 'returns user set custom maintenance mode message' do
            custom_message = 'Maintenance window ends at 00:00.'
            stub_application_setting(maintenance_mode_message: custom_message)

            expect(helper.read_only_message).to match(/#{custom_message}/)
          end
        end

        context 'when disabled' do
          before do
            stub_maintenance_mode_setting(false)
          end

          it 'returns nil' do
            expect(helper.read_only_message).to be_nil
          end
        end
      end
    end
  end

  describe '#read_only_description', :geo do
    context 'when not in a Geo secondary' do
      context 'with maintenance mode' do
        context 'when enabled' do
          before do
            stub_maintenance_mode_setting(true)
          end

          it 'returns read-only message' do
            expect(helper.read_only_description).to match('You are on a read-only GitLab instance.')
          end
        end

        context 'when disabled' do
          before do
            stub_maintenance_mode_setting(false)
          end

          it 'returns nil' do
            expect(helper.read_only_description).to be_nil
          end
        end
      end
    end

    context 'when in a Geo Secondary' do
      let_it_be(:geo_primary) { create(:geo_node, :primary) }

      before do
        stub_current_geo_node(build_stubbed(:geo_node))
      end

      context 'with maintenance mode' do
        context 'when enabled' do
          before do
            stub_maintenance_mode_setting(true)
          end

          it 'returns nil' do
            expect(helper.read_only_description).to be_nil
          end
        end

        context 'when disabled' do
          before do
            stub_maintenance_mode_setting(false)
          end

          it 'returns nil' do
            expect(helper.read_only_description).to be_nil
          end
        end
      end
    end
  end

  describe '#geo_secondary_read_only_description', :geo do
    context 'when not in a Geo secondary' do
      it 'returns nil' do
        expect(helper.geo_secondary_read_only_description).to be_nil
      end

      context 'with maintenance mode' do
        context 'when enabled' do
          before do
            stub_maintenance_mode_setting(true)
          end

          it 'returns nil' do
            expect(helper.geo_secondary_read_only_description).to be_nil
          end
        end

        context 'when disabled' do
          before do
            stub_maintenance_mode_setting(false)
          end

          it 'returns nil' do
            expect(helper.geo_secondary_read_only_description).to be_nil
          end
        end
      end
    end

    context 'when in a Geo Secondary' do
      let_it_be(:geo_primary) { create(:geo_node, :primary) }

      before do
        stub_current_geo_node(build_stubbed(:geo_node))
      end

      it 'returns a read-only Geo message', :aggregate_failures do
        expect(helper.geo_secondary_read_only_description).to match(/You are on a secondary/)
        expect(helper.geo_secondary_read_only_description).to match(/If you want to make changes, you must visit the primary site./)
      end

      it 'returns a limited actions message when @limited_actions_message is true' do
        assign(:limited_actions_message, true)

        expect(helper.geo_secondary_read_only_description).to match(/You may be able to make a limited amount of changes or perform a limited amount of actions on this page/)
      end

      it 'includes a warning about database lag', :aggregate_failures do
        allow_next_instance_of(::Gitlab::Geo::HealthCheck) do |health_check|
          allow(health_check).to receive(:db_replication_lag_seconds).and_return(120)
        end

        expect(helper.geo_secondary_read_only_description).to match(/If you want to make changes, you must visit the primary site./)
        expect(helper.geo_secondary_read_only_description).to match(/The database is currently 2 minutes behind the primary site/)
      end

      it 'does not include a warning about database lag when replication is disabled', :aggregate_failures do
        allow_next_instance_of(::Gitlab::Geo::HealthCheck) do |health_check|
          allow(health_check).to receive(:logical_replication_mode?).and_return(false)
        end
        allow_next_instance_of(::Gitlab::Geo::HealthCheck::Streaming) do |streaming|
          allow(streaming).to receive(:enabled?).and_return(false)
        end

        expect(helper.geo_secondary_read_only_description).to match(/If you want to make changes, you must visit the primary site./)
        expect(helper.geo_secondary_read_only_description).not_to match(/The database is currently/)
      end

      context 'when logical replication is in use' do
        before do
          allow_next_instance_of(::Gitlab::Geo::HealthCheck) do |health_check|
            allow(health_check).to receive(:logical_replication_mode?).and_return(true)
          end
          allow(Gitlab::Geo::LogicalReplication::SubscriberStatus).to receive(:new).and_return(
            instance_double(Gitlab::Geo::LogicalReplication::SubscriberStatus, lag_seconds: 120)
          )
        end

        it 'includes a warning about database lag' do
          expect(helper.geo_secondary_read_only_description).to match(/The database is currently 2 minutes behind the primary site/)
        end
      end

      context 'with event lag' do
        it 'includes a lag warning about a node lag', :aggregate_failures do
          event_log = create(:geo_event_log, created_at: 4.minutes.ago)
          create(:geo_event_log, created_at: 3.minutes.ago)
          create(:geo_event_log_state, event_id: event_log.id)

          expect(helper.geo_secondary_read_only_description).to match(/If you want to make changes, you must visit the primary site./)
          expect(helper.geo_secondary_read_only_description).to match(/The site is currently 3 minutes behind the primary/)
        end

        it 'does not include a lag warning because the last event is too fresh', :aggregate_failures do
          event_log = create(:geo_event_log, created_at: 3.minutes.ago)
          create(:geo_event_log)
          create(:geo_event_log_state, event_id: event_log.id)

          expect(helper.geo_secondary_read_only_description).to match(/If you want to make changes, you must visit the primary site./)
          expect(helper.geo_secondary_read_only_description).not_to match(/The site is currently 3 minutes behind the primary/)
        end

        it 'does not include a lag warning because the last event is processed', :aggregate_failures do
          event_log = create(:geo_event_log, created_at: 3.minutes.ago)
          create(:geo_event_log_state, event_id: event_log.id)

          expect(helper.geo_secondary_read_only_description).to match(/If you want to make changes, you must visit the primary site./)
          expect(helper.geo_secondary_read_only_description).not_to match(/The site is currently 3 minutes behind the primary/)
        end

        it 'does not include a lag warning because there are no events yet', :aggregate_failures do
          expect(helper.geo_secondary_read_only_description).to match(/If you want to make changes, you must visit the primary site./)
          expect(helper.geo_secondary_read_only_description).not_to match(/minutes behind the primary/)
        end
      end
    end
  end

  describe '#autocomplete_data_sources', feature_category: :team_planning do
    def expect_autocomplete_data_sources(object, noteable_type, source_keys)
      sources = helper.autocomplete_data_sources(object, noteable_type)
      expect(sources.keys).to match_array(source_keys)
      sources.each_key do |key|
        expect(sources[key]).not_to be_nil
      end
    end

    context 'for group' do
      let(:autocomplete_data_sources) { [:members, :issues, :mergeRequests, :labels, :commands, :milestones, :epics, :wikis] }
      let(:object) { build_stubbed(:group) }
      let(:noteable_type) { Epic }

      context 'when licensed features are disabled' do
        before do
          stub_licensed_features(security_dashboard: false, iterations: false)
        end

        it 'returns paths for autocomplete_sources_controller', :aggregate_failures do
          expect_autocomplete_data_sources(object, noteable_type, autocomplete_data_sources)
        end
      end

      context 'when licensed features are enabled' do
        before do
          stub_licensed_features(security_dashboard: true, iterations: true)
        end

        it 'returns paths for autocomplete_sources_controller including iterations and vulnerabilities', :aggregate_failures do
          expect_autocomplete_data_sources(object, noteable_type, autocomplete_data_sources + [:iterations, :vulnerabilities])
        end
      end
    end

    context 'for project' do
      let(:autocomplete_data_sources) { [:members, :issues, :mergeRequests, :labels, :commands, :milestones, :snippets, :contacts, :wikis] }
      let(:object) { build_stubbed(:project) }
      let(:noteable_type) { Issue }

      context 'when licensed features are enabled' do
        before do
          stub_licensed_features(epics: true, security_dashboard: true, iterations: true)
        end

        it 'returns paths for autocomplete_sources_controller for personal projects' do
          expect_autocomplete_data_sources(object, noteable_type, autocomplete_data_sources + [:vulnerabilities])
        end

        it 'returns paths for autocomplete_sources_controller including epics, iterations and vulnerabilities for group projects' do
          group_project = build_stubbed(:project, group: build_stubbed(:group))

          expect_autocomplete_data_sources(group_project, noteable_type, autocomplete_data_sources + [:epics, :iterations, :vulnerabilities])
        end
      end

      context 'when licensed features are disabled' do
        before do
          stub_licensed_features(epics: false, security_dashboard: false, iterations: false)
        end

        it 'returns paths for autocomplete_sources_controller' do
          expect_autocomplete_data_sources(object, noteable_type, autocomplete_data_sources)
        end
      end
    end
  end

  describe '#geo_configured_node_name', :geo do
    it 'returns the configured Geo site name' do
      stub_current_node_name('Wrong name')

      expect(helper.geo_configured_node_name).to eq('Wrong name')
    end
  end

  describe '#show_geo_misconfigured_banner?', :geo, :do_not_mock_admin_mode_setting do
    let_it_be(:admin) { create(:admin) }
    let_it_be(:user) { create(:user) }

    context 'when Geo sites exist but none match the current site' do
      before do
        stub_geo_nodes_exist_but_none_match_current_node
      end

      it 'returns true for an admin' do
        allow(helper).to receive(:current_user).and_return(admin)

        expect(helper.show_geo_misconfigured_banner?).to be(true)
      end

      it 'returns false for a non-admin' do
        allow(helper).to receive(:current_user).and_return(user)

        expect(helper.show_geo_misconfigured_banner?).to be_falsey
      end

      it 'returns false for an anonymous user' do
        allow(helper).to receive(:current_user).and_return(nil)

        expect(helper.show_geo_misconfigured_banner?).to be_falsey
      end
    end

    context 'when the current site is found' do
      before do
        stub_current_geo_node(create(:geo_node))
        allow(helper).to receive(:current_user).and_return(admin)
      end

      it 'returns false' do
        expect(helper.show_geo_misconfigured_banner?).to be(false)
      end
    end

    context 'when Geo is not enabled' do
      before do
        allow(::Gitlab::Geo).to receive_messages(enabled?: false, current_node: nil)
        allow(helper).to receive(:current_user).and_return(admin)
      end

      it 'returns false' do
        expect(helper.show_geo_misconfigured_banner?).to be(false)
      end
    end
  end

  context 'when both CE and EE has partials with the same name' do
    let(:partial) { 'admin/users/stats_cards' }
    let(:view) { 'projects/merge_requests/show' }
    let(:project) { build_stubbed(:project) }

    describe '#render_ce' do
      before do
        helper.instance_variable_set(:@project, project)

        allow(project).to receive(:self_deletion_scheduled?)
      end

      it 'renders the CE partial' do
        helper.render_ce(partial)

        expect(project).not_to receive(:self_deletion_scheduled?)
      end
    end

    describe '#find_ce_template' do
      let(:expected_partial_path) do
        "app/views/#{File.dirname(partial)}/_#{File.basename(partial)}.html.haml"
      end

      let(:expected_view_path) do
        "app/views/#{File.dirname(view)}/#{File.basename(view)}.html.haml"
      end

      it 'finds the CE partial', :aggregate_failures do
        ce_partial = helper.find_ce_template(partial)

        expect(ce_partial.short_identifier).to eq(expected_partial_path)

        # And it could still find the EE partial
        ee_partial = helper.lookup_context.find(partial, [], true)
        expect(ee_partial.short_identifier).to eq("ee/#{expected_partial_path}")
      end

      it 'finds the CE view', :aggregate_failures do
        ce_view = helper.find_ce_template(view)

        expect(ce_view.short_identifier).to eq(expected_view_path)

        # And it could still find the EE view
        ee_view = helper.lookup_context.find(view, [], false)
        expect(ee_view.short_identifier).to eq("ee/#{expected_view_path}")
      end
    end
  end

  describe '#ce_lookup_context' do
    let(:ce_path) { Rails.root.join('app/views').to_s }
    let(:ee_path) { Rails.root.join('ee/app/views').to_s }
    let(:domain_ce_path) { Rails.root.join('domains/example/app/views').to_s }
    let(:domain_ee_path) { Rails.root.join('domains/example/ee/app/views').to_s }

    before do
      lookup_context = ActionView::LookupContext.new([ce_path, ee_path, domain_ce_path, domain_ee_path])

      allow(helper).to receive(:lookup_context).and_return(lookup_context)
    end

    it 'keeps CE view paths and rejects EE view paths' do
      paths = helper.ce_lookup_context.view_paths.paths.map(&:to_path)

      expect(paths).to eq([ce_path, domain_ce_path])
    end
  end

  describe '#add_page_specific_style' do
    it 'only adds the same style to a page once' do
      expect(helper).to receive(:universal_stylesheet_link_tag).with('a/path').once

      2.times { helper.add_page_specific_style('a/path') }
    end
  end

  describe '#page_class', feature_category: :chat_engine do
    let(:renders) { true }
    let(:component) { instance_double(::DuoChatPanel::Component, render?: renders) }

    subject(:page_class) { helper.page_class.flatten }

    before do
      allow(::DuoChatPanel::Component).to receive(:new).and_return(component)
    end

    describe 'with-bloom' do
      context 'when the Duo chat panel renders' do
        it { is_expected.to include('with-bloom') }
      end

      context 'when the Duo chat panel does not render' do
        let(:renders) { false }

        it { is_expected.not_to include('with-bloom') }
      end

      it 'memoizes the panel render check across calls' do
        expect(component).to receive(:render?).once

        2.times { helper.page_class }
      end
    end

    it 'memoizes the panel render check across calls' do
      expect(component).to receive(:render?).once

      2.times { helper.page_class }
    end
  end
end

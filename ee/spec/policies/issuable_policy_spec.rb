# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IssuablePolicy, :models, feature_category: :team_planning do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:non_member) { create(:user) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:planner) { create(:user) }
  let_it_be(:reporter) { create(:user) }
  let_it_be(:developer) { create(:user) }

  def permissions(user, issue)
    described_class.new(user, issue)
  end

  describe '#rules' do
    shared_examples 'issuable resource links access' do
      context 'with non_member on incident_issue' do
        subject { permissions(non_member, incident_issue) }

        it 'disallows non members' do
          expect_disallowed(:admin_issuable_resource_link, :read_issuable_resource_link)
        end
      end

      context 'with guest on incident_issue' do
        subject { permissions(guest, incident_issue) }

        it 'disallows guests' do
          expect_disallowed(:admin_issuable_resource_link, :read_issuable_resource_link)
        end
      end

      context 'with planner on incident_issue' do
        subject { permissions(planner, incident_issue) }

        it 'disallows planners' do
          expect_disallowed(:admin_issuable_resource_link, :read_issuable_resource_link)
        end
      end

      context 'with a non-incident issue type' do
        where(role: %i[non_member guest developer planner reporter])

        with_them do
          subject { permissions(public_send(role), issue) }

          it { expect_disallowed(:admin_issuable_resource_link, :read_issuable_resource_link) }
        end
      end
    end

    context 'in a public project' do
      let_it_be(:project) { create(:project, :public) }
      let_it_be(:issue) { create(:issue, project: project) }
      let_it_be(:incident_issue) { create(:incident, project: project, author: developer) }

      before_all do
        project.add_guest(guest)
        project.add_planner(planner)
        project.add_reporter(reporter)
        project.add_developer(developer)
      end

      context 'Create, read, delete issuable resource links' do
        context 'when available' do
          before do
            allow(::Gitlab::IncidentManagement).to receive(:issuable_resource_links_available?).with(project).and_return(true)
          end

          it_behaves_like 'issuable resource links access'

          context 'with developer on incident_issue' do
            subject { permissions(developer, incident_issue) }

            it 'allows developers' do
              expect_allowed(:admin_issuable_resource_link, :read_issuable_resource_link)
            end
          end

          context 'with reporter on incident_issue' do
            subject { permissions(reporter, incident_issue) }

            it 'allows reporters' do
              expect_allowed(:admin_issuable_resource_link, :read_issuable_resource_link)
            end
          end
        end

        context 'when not available' do
          before do
            allow(::Gitlab::IncidentManagement).to receive(:issuable_resource_links_available?).with(project).and_return(false)
          end

          it_behaves_like 'issuable resource links access'

          context 'with developer on incident_issue' do
            subject { permissions(developer, incident_issue) }

            it 'disallows developers' do
              expect_disallowed(:admin_issuable_resource_link, :read_issuable_resource_link)
            end
          end

          context 'with reporter on incident_issue' do
            subject { permissions(reporter, incident_issue) }

            it 'disallows reporters' do
              expect_disallowed(:admin_issuable_resource_link, :read_issuable_resource_link)
            end
          end
        end
      end
    end

    context 'in a private project' do
      let_it_be(:project) { create(:project, :private) }
      let_it_be(:issue) { create(:issue, project: project) }
      let_it_be(:incident_issue) { create(:incident, project: project, author: developer) }

      before_all do
        project.add_guest(guest)
        project.add_planner(planner)
        project.add_reporter(reporter)
        project.add_developer(developer)
      end

      context 'Create, read, delete issuable resource links' do
        context 'when available' do
          before do
            allow(::Gitlab::IncidentManagement).to receive(:issuable_resource_links_available?).with(project).and_return(true)
          end

          it_behaves_like 'issuable resource links access'

          context 'with developer on incident_issue' do
            subject { permissions(developer, incident_issue) }

            it 'allows developers' do
              expect_allowed(:admin_issuable_resource_link, :read_issuable_resource_link)
            end
          end

          context 'with reporter on incident_issue' do
            subject { permissions(reporter, incident_issue) }

            it 'allows reporters' do
              expect_allowed(:admin_issuable_resource_link, :read_issuable_resource_link)
            end
          end
        end
      end
    end

    context 'in an archived project' do
      let_it_be(:project) { create(:project, :private, :archived) }
      let_it_be(:reporter_incident) { create(:incident, project: project, author: reporter) }

      before_all do
        project.add_reporter(reporter)
      end

      context 'with reporter on reporter_incident' do
        subject { permissions(reporter, reporter_incident) }

        it 'disallows managing metric images even for the incident author' do
          expect_allowed(:read_issuable_metric_image)
          expect_disallowed(:upload_issuable_metric_image, :update_issuable_metric_image, :delete_issuable_metric_image)
        end
      end
    end

    describe 'trigger_amazon_q' do
      let_it_be(:group) { create(:group, :private) }
      let_it_be_with_reload(:project) { create(:project, :private, group: group) }
      let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
      let_it_be(:guest_issue) { create(:issue, project: project, author: guest) }
      let(:user) { developer }
      let(:amazon_q_enabled) { true }

      before_all do
        project.add_guest(guest)
        project.add_reporter(reporter)
        project.add_developer(developer)
      end

      where(:user_role, :issuable_type, :duo_features_enabled, :amazon_q_enabled, :allowed) do
        :developer  | :guest_issue         | true  | true  | true
        :developer  | :non_persisted_issue | true  | true  | true
        :developer  | :merge_request       | true  | true  | true
        :non_member | :merge_request       | true  | true  | false
        :developer  | :epic                | true  | true  | false
        :reporter   | :guest_issue         | true  | true  | false
        :developer  | :guest_issue         | false | true  | false
        :developer  | :guest_issue         | true  | false | false
      end

      with_them do
        let(:issuable) do
          case issuable_type
          when :guest_issue then guest_issue
          when :non_persisted_issue then build(:issue, project: project)
          when :merge_request then merge_request
          when :epic then build(:epic, group: project.group)
          end
        end

        subject { permissions(send(user_role), issuable) }

        before do
          if duo_features_enabled == false
            project.update!(duo_features_enabled: false)
            project.namespace.namespace_settings.update!(duo_features_enabled: true)
          end

          allow(::Ai::AmazonQ).to receive(:enabled?).and_return(amazon_q_enabled)
        end

        it 'returns the correct permission' do
          if allowed
            expect_allowed(:trigger_amazon_q)
          else
            expect_disallowed(:trigger_amazon_q)
          end
        end
      end
    end
  end
end

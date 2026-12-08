# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::GitAuditEvent, feature_category: :source_code_management do
  let_it_be(:player) { create(:user) }
  let_it_be(:group) { create(:group, :public) }
  let_it_be(:project) { create(:project) }

  subject { described_class.new(player, project) }

  describe '#enabled?' do
    let_it_be(:user) { player }
    let_it_be(:key) { create(:key, user: user) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:destination) { create(:audit_events_group_external_streaming_destination, group: group) }

    before do
      stub_licensed_features(external_audit_events: true)
    end

    context 'with different players' do
      context 'when player is ::API::Support::GitAccessActor' do
        subject { described_class.new(git_access_actor, project) }

        context 'with a user and key' do
          let_it_be(:git_access_actor) { ::API::Support::GitAccessActor.new(user: user, key: key) }

          it 'is enabled' do
            expect(subject.enabled?).to be_truthy
          end
        end

        context 'with a deploy token' do
          let(:deploy_token) { create(:deploy_token) }
          let(:git_access_actor) { ::API::Support::GitAccessActor.new(deploy_token: deploy_token) }

          it 'is enabled' do
            expect(subject.enabled?).to be_truthy
          end
        end

        context 'with a deploy key with a user' do
          let(:deploy_key) { create(:deploy_key, :owned) }
          let(:git_access_actor) { ::API::Support::GitAccessActor.new(key: deploy_key) }

          it 'is enabled' do
            expect(subject.enabled?).to be_truthy
          end
        end

        context 'with a deploy key without a user' do
          let(:deploy_key) { create(:deploy_key) }
          let(:git_access_actor) { ::API::Support::GitAccessActor.new(key: deploy_key) }

          it 'is enabled' do
            expect(subject.enabled?).to be_truthy
          end
        end
      end

      context 'when player is a regular user' do
        it 'is enabled' do
          expect(subject.enabled?).to be_truthy
        end
      end

      context 'when player is nil' do
        let(:player) { nil }

        it 'is disabled' do
          expect(subject.enabled?).to be_falsey
        end
      end

      context 'when player is a ghost user' do
        let(:player) { create(:user, :ghost) }

        it 'is enabled' do
          expect(subject.enabled?).to be_truthy
        end
      end

      context 'when player is a bot user' do
        let(:player) { create(:user, :project_bot) }

        it 'is enabled' do
          expect(subject.enabled?).to be_truthy
        end
      end

      context 'when player is a deploy token' do
        let(:player) { create(:deploy_token) }

        it 'is enabled' do
          expect(subject.enabled?).to be_truthy
        end
      end
    end

    context 'when project is nil' do
      let(:project) { nil }

      it 'is disabled' do
        expect(subject.enabled?).to be_falsey
      end
    end

    context 'with streaming destinations' do
      let_it_be(:other_group) { create(:group) }
      let_it_be(:project) { create(:project, namespace: other_group) }

      def create_group_destination(*traits)
        create(:audit_events_group_external_streaming_destination, *traits, group: other_group)
      end

      it 'is disabled when no destination exists' do
        expect(subject.enabled?).to be(false)
      end

      context 'when skip_unstreamed_git_audit_callbacks is disabled' do
        before do
          stub_feature_flags(skip_unstreamed_git_audit_callbacks: false)
        end

        it 'is enabled when no destination exists' do
          expect(subject.enabled?).to be(true)
        end
      end

      it 'checks the destinations with at most two queries' do
        project.group.root_ancestor # loaded by the access checks of a real request

        expect { subject.enabled? }.not_to exceed_query_limit(2)
      end

      it 'is disabled when the destination is inactive' do
        create_group_destination(:inactive)

        expect(subject.enabled?).to be(false)
      end

      it 'is disabled when the destination allows other event types only' do
        create(:audit_events_group_event_type_filters, external_streaming_destination: create_group_destination)

        expect(subject.enabled?).to be(false)
      end

      it 'is enabled when the destination allows the event type' do
        create(:audit_events_group_event_type_filters, external_streaming_destination: create_group_destination,
          audit_event_type: described_class::EVENT_NAME)

        expect(subject.enabled?).to be(true)
      end

      it 'is enabled for a project in a subgroup of a group with a destination' do
        create_group_destination
        subgroup_project = create(:project, namespace: create(:group, parent: other_group))

        expect(described_class.new(player, subgroup_project).enabled?).to be(true)
      end

      it 'is disabled when the group is not licensed to stream' do
        create_group_destination
        stub_licensed_features(external_audit_events: false)

        expect(subject.enabled?).to be(false)
      end

      it 'is disabled in silent mode' do
        create_group_destination
        stub_application_setting(silent_mode_enabled: true)

        expect(subject.enabled?).to be(false)
      end

      context 'with an instance destination' do
        before do
          create(:audit_events_instance_external_streaming_destination)
        end

        it 'is enabled for a group project' do
          expect(subject.enabled?).to be(true)
        end

        it 'is enabled for a personal project' do
          expect(described_class.new(player, create(:project)).enabled?).to be(true)
        end
      end

      it 'is disabled for a personal project without an instance destination' do
        expect(described_class.new(player, create(:project)).enabled?).to be(false)
      end

      context 'when the event is sent' do
        using RSpec::Parameterized::TableSyntax

        where(:destination, :silent_mode, :streamed) do
          true  | false | true
          false | false | false
          true  | true  | false
        end

        with_them do
          before do
            stub_licensed_features(external_audit_events: true, admin_audit_log: true)
            stub_application_setting(silent_mode_enabled: silent_mode)
            create_group_destination if destination
          end

          it 'is enabled exactly when the event is enqueued for streaming' do
            expect(subject.enabled?).to be(streamed)
            expect(AuditEvents::AuditEventStreamingWorker).to receive(:perform_async).exactly(streamed ? 1 : 0).times

            subject.send_audit_event({ protocol: 'ssh', action: 'git-upload-pack', verb: 'clone' })
          end
        end
      end
    end
  end

  describe '#send_audit_event' do
    let(:msg) { 'valid_msg' }

    context 'with audit event' do
      let_it_be(:project) { create(:project, namespace: group) }

      before do
        allow(::Gitlab::Audit::Auditor).to receive(:audit)
      end

      context 'when player is a regular user' do
        it 'sends git audit event' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(
            name: 'repository_git_operation',
            stream_only: true,
            author: player,
            scope: project,
            target: project,
            message: msg
          )).once

          subject.send_audit_event(msg)
        end
      end

      context 'when player is ::API::Support::GitAccessActor' do
        let_it_be(:user) { player }
        let_it_be(:key) { create(:key, user: user) }
        let_it_be(:git_access_actor) { ::API::Support::GitAccessActor.new(user: user, key: key) }

        subject { described_class.new(git_access_actor, project) }

        it 'sends git audit event' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(
            name: 'repository_git_operation',
            stream_only: true,
            author: git_access_actor.resolved_identity,
            scope: project,
            target: project,
            message: msg
          )).once

          subject.send_audit_event(msg)
        end
      end

      context 'when message contains ip_address' do
        let(:msg) { { action: 'push', ip_address: '192.168.1.1' } }

        it 'extracts ip_address and includes it in audit context' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(
            name: 'repository_git_operation',
            stream_only: true,
            author: player,
            scope: project,
            target: project,
            message: { action: 'push' },
            ip_address: '192.168.1.1'
          )).once

          subject.send_audit_event(msg)
        end
      end

      context 'when request with user_agent is provided' do
        let(:user_agent) { 'git/2.40.0' }
        let(:request) { instance_double(ActionDispatch::Request, user_agent: user_agent) }

        subject { described_class.new(player, project, request) }

        it 'includes sanitized user_agent in additional_details' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(
            name: 'repository_git_operation',
            stream_only: true,
            author: player,
            scope: project,
            target: project,
            message: msg,
            additional_details: a_hash_including(user_agent: user_agent)
          )).once

          subject.send_audit_event(msg)
        end
      end

      context 'when request is not provided' do
        it 'does not include user_agent in additional_details' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(
            name: 'repository_git_operation',
            stream_only: true,
            author: player,
            scope: project,
            target: project,
            message: msg,
            additional_details: {}
          )).once

          subject.send_audit_event(msg)
        end
      end
    end

    context 'without audit event' do
      context 'when author is blank' do
        let_it_be(:player) { nil }

        it 'does not send git audit event' do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          subject.send_audit_event(msg)
        end
      end

      context 'when project is blank' do
        let_it_be(:project) { nil }

        it 'does not send git audit event' do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          subject.send_audit_event(msg)
        end
      end
    end
  end
end

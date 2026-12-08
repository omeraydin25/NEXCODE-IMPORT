# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Integrations::AuditService, feature_category: :integrations do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:integration) { create(:asana_integration, :group, group: group) }

  let(:action) { :created }

  subject(:execute) { described_class.new(integration: integration, author: user, action: action).execute }

  describe '#execute' do
    context 'with a group integration' do
      where(:action) { described_class::ACTIONS }

      with_them do
        it 'records an audit event on the group with no extra data' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
            name: "integration_#{action}",
            author: user,
            scope: group,
            target: group,
            message: "Asana integration was #{action}"
          )

          execute
        end
      end

      context 'when the author uses another locale' do
        it 'records the message in the default locale' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit)
            .with(a_hash_including(message: 'Asana integration was created'))

          ::Gitlab::I18n.with_locale(:de) do
            allow(integration.class).to receive(:title) { I18n.locale == :en ? 'Asana' : 'Translated' }

            execute
          end
        end
      end

      context 'without an action' do
        subject(:execute) { described_class.new(integration: integration, author: user).execute }

        context 'when the integration already existed' do
          let(:integration) { ::Integrations::Asana.find(super().id) }

          it 'records an update' do
            expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(name: 'integration_updated'))

            execute
          end
        end

        context 'when the integration was just created' do
          let(:integration) { create(:asana_integration, project: project) }

          it 'records the creation' do
            expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(name: 'integration_created'))

            execute
          end
        end
      end

      context 'with an unknown action' do
        let(:action) { :other }

        it 'raises an error' do
          expect { execute }.to raise_error(ArgumentError)
        end
      end

      context 'with a project integration' do
        let_it_be(:integration) { create(:asana_integration, project: project) }

        it 'records the audit event on the project' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(a_hash_including(scope: project, target: project))

          execute
        end
      end

      context 'with an instance integration' do
        let_it_be(:integration) { create(:asana_integration, :instance) }

        it 'records the audit event on the instance' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit)
            .with(a_hash_including(scope: an_instance_of(::Gitlab::Audit::InstanceScope)))

          execute
        end
      end

      it 'creates an audit event', :aggregate_failures do
        expect { execute }.to change { AuditEvents::GroupAuditEvent.count }.by(1)

        event = AuditEvents::GroupAuditEvent.last
        expect(event).to have_attributes(author_id: user.id, group_id: group.id)
        expect(event.details).to include(
          event_name: 'integration_created',
          custom_message: 'Asana integration was created'
        )
      end
    end
  end
end

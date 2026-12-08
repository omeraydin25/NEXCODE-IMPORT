# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::ContainerRepository::DeleteTagsService, feature_category: :container_registry do
  using RSpec::Parameterized::TableSyntax
  include_context 'container repository delete tags service shared context'

  let(:service) { described_class.new(project, user, params) }

  let_it_be(:available_service_classes) do
    [
      ::Projects::ContainerRepository::Gitlab::DeleteTagsService,
      ::Projects::ContainerRepository::ThirdParty::DeleteTagsService
    ]
  end

  shared_examples 'logging a success response' do
    it 'logs an info message' do
      expect(service).to receive(:log_info).with(
        {
          service_class: 'Projects::ContainerRepository::DeleteTagsService',
          message: 'deleted tags',
          container_repository_id: repository.id,
          project_id: repository.project_id,
          deleted_tags_count: tags.size
        }
      )

      subject
    end
  end

  shared_examples 'logging an error response' do |message: 'could not delete tags', extra_log: {}|
    it 'logs an error message' do
      log_data = {
        service_class: 'Projects::ContainerRepository::DeleteTagsService',
        message: message,
        container_repository_id: repository.id,
        project_id: repository.project_id
      }

      log_data.merge!(extra_log) if extra_log.any?

      expect(service).to receive(:log_error).with(log_data)

      subject
    end
  end

  shared_examples 'calling the correct delete tags service' do |expected_service_class|
    let(:service_response) { { status: :success, deleted: tags } }
    let(:excluded_service_class) { available_service_classes.excluding(expected_service_class).first }

    let(:service_double) { double }

    before do
      if expected_service_class == ::Projects::ContainerRepository::Gitlab::DeleteTagsService
        allow(expected_service_class).to receive(:new).with(
          { current_user: user, container_repository: repository, tag_names: tags }
        ).and_return(service_double)
      elsif expected_service_class == ::Projects::ContainerRepository::ThirdParty::DeleteTagsService
        allow(expected_service_class).to receive(:new).with(repository, tags).and_return(service_double)
      end

      allow(excluded_service_class).to receive(:new)
      allow(service_double).to receive(:execute).and_return(service_response)
    end

    shared_examples 'calling only the expected service' do
      it 'calls only the expected service', :aggregate_failures do
        expect(subject).to include(status: expected_status)
        expect(expected_service_class).to have_received(:new)
        expect(excluded_service_class).not_to have_received(:new)
        expect(service_double).to have_received(:execute)
      end
    end

    it_behaves_like 'calling only the expected service' do
      let(:expected_status) { :success }
    end

    it_behaves_like 'logging a success response'

    context 'with an error service response' do
      let(:service_response) { { status: :error, message: 'could not delete tags' } }

      it_behaves_like 'calling only the expected service' do
        let(:expected_status) { :error }
      end

      it_behaves_like 'logging an error response'
    end
  end

  shared_examples 'handling invalid params' do
    context 'with invalid params' do
      before do
        allow(::Projects::ContainerRepository::Gitlab::DeleteTagsService).to receive(:new)
        allow(::Projects::ContainerRepository::ThirdParty::DeleteTagsService).to receive(:new)
        allow(repository.client).to receive(:delete_repository_tag_by_digest)
      end

      shared_examples 'returning an error without deleting tags' do
        it 'returns an error without deleting tags', :aggregate_failures do
          expect(subject).to include(status: :error)
          expect(::Projects::ContainerRepository::Gitlab::DeleteTagsService).not_to have_received(:new)
          expect(::Projects::ContainerRepository::ThirdParty::DeleteTagsService).not_to have_received(:new)
          expect(repository.client).not_to have_received(:delete_repository_tag_by_digest)
        end
      end

      context 'when no params are specified' do
        let_it_be(:params) { {} }

        it_behaves_like 'returning an error without deleting tags'
      end

      context 'with empty tags' do
        let_it_be(:tags) { [] }

        it_behaves_like 'returning an error without deleting tags'
      end
    end
  end

  shared_examples 'supporting fast delete' do
    context 'when the registry supports fast delete' do
      before do
        allow(repository.client).to receive(:supports_tag_delete?).and_return(true)
      end

      it_behaves_like 'calling the correct delete tags service', ::Projects::ContainerRepository::Gitlab::DeleteTagsService

      it_behaves_like 'handling invalid params'

      context 'with the real service' do
        before do
          stub_delete_reference_requests(tags)
          expect_delete_tags(tags)
        end

        it { is_expected.to include(status: :success) }

        it_behaves_like 'logging a success response'
      end

      context 'with a timeout error' do
        before do
          expect_next_instance_of(::Projects::ContainerRepository::Gitlab::DeleteTagsService) do |delete_service|
            allow(delete_service).to receive(:delete_tags).and_raise(::Projects::ContainerRepository::Gitlab::DeleteTagsService::TimeoutError)
          end
        end

        it { is_expected.to include(status: :error, message: 'error while deleting tags') }

        it_behaves_like 'logging an error response', message: 'error while deleting tags', extra_log: { deleted_tags_count: 0 }
      end
    end
  end

  describe '#execute' do
    let(:tags) { %w[A Ba] }

    subject { service.execute(repository) }

    context 'without permissions' do
      it { is_expected.to include(status: :error) }
    end

    context 'with permissions' do
      before do
        project.add_developer(user)
      end

      it_behaves_like 'supporting fast delete'

      context 'when the registry does not support fast delete' do
        before do
          allow(repository.client).to receive(:supports_tag_delete?).and_return(false)
        end

        it_behaves_like 'calling the correct delete tags service', ::Projects::ContainerRepository::ThirdParty::DeleteTagsService

        it_behaves_like 'handling invalid params'
      end
    end

    context 'without user' do
      let_it_be(:user) { nil }

      context 'when not run by a cleanup policy' do
        it { is_expected.to include(status: :error) }
      end

      context 'when run by a cleanup policy' do
        let(:params) { { tags: tags, container_expiration_policy: true } }

        it_behaves_like 'supporting fast delete'
      end
    end
  end
end

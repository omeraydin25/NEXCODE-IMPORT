# frozen_string_literal: true

require 'spec_helper'

# Verify the shared rule that AR must confirm a resource before a parent
# is named. Grant and revoke specs cover the operation-specific behavior.
RSpec.describe ArtifactRegistry::BaseService, feature_category: :artifact_registry do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:user, organization: organization) }
  let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }

  let(:namespace_id) { namespace_mapping.ar_namespace_id }
  let(:resource_id) { Gitlab::Utils.uuid_v7 }
  let(:ar_client) { instance_double(ArtifactRegistry::Client) }
  let(:submitted_resource_ids) { [resource_id] }

  # A minimal subclass, so the seam is exercised without either real service's
  # validation in the way. Only submitted_resource_ids is required of it.
  let(:service_class) do
    Class.new(described_class) do
      def initialize(current_user:, organization:, resource_ids:)
        @current_user = current_user
        @organization = organization
        @resource_ids = resource_ids
      end

      # Public so the spec can drive the seam directly.
      def parent_for(resource_id)
        verified_ancestor_for(resource_id)
      end

      private

      attr_reader :resource_ids

      alias_method :submitted_resource_ids, :resource_ids
    end
  end

  let(:service) do
    service_class.new(current_user: current_user, organization: organization, resource_ids: submitted_resource_ids)
  end

  before do
    allow(ArtifactRegistry::Client).to receive(:new).and_return(ar_client)
    allow(ar_client).to receive(:verify_repositories).and_return([])
  end

  describe '#verified_ancestor_for' do
    context 'when AR confirms the repository belongs to the namespace' do
      it 'names the namespace as its parent' do
        expect(service.parent_for(resource_id)).to eq(namespace_id)
      end
    end

    context 'when AR says the repository does not belong to the namespace' do
      before do
        allow(ar_client).to receive(:verify_repositories).and_return([resource_id])
      end

      it 'names no parent, so IAM still requires a role on the repository itself' do
        expect(service.parent_for(resource_id)).to be_nil
      end
    end

    context 'when the resource is the namespace itself' do
      let(:submitted_resource_ids) { [namespace_id] }

      it 'names no parent and never asks AR', :aggregate_failures do
        expect(ar_client).not_to receive(:verify_repositories)

        expect(service.parent_for(namespace_id)).to be_nil
      end
    end

    context 'when the resource is the organization itself' do
      let(:submitted_resource_ids) { [organization.uuid] }

      it 'names no parent, since the namespace does not sit above the organization' do
        expect(service.parent_for(organization.uuid)).to be_nil
      end
    end

    context 'when the organization has no Artifact Registry namespace' do
      let_it_be(:other_organization) { create(:organization) }

      let(:service) do
        service_class.new(current_user: current_user, organization: other_organization, resource_ids: [resource_id])
      end

      it 'names no parent and never asks AR', :aggregate_failures do
        expect(ar_client).not_to receive(:verify_repositories)

        expect(service.parent_for(resource_id)).to be_nil
      end
    end

    it 'asks AR once however many resources are resolved' do
      other_resource_id = Gitlab::Utils.uuid_v7
      service = service_class.new(
        current_user: current_user, organization: organization, resource_ids: [resource_id, other_resource_id]
      )

      expect(ar_client).to receive(:verify_repositories).once.and_return([])

      service.parent_for(resource_id)
      service.parent_for(other_resource_id)
    end
  end

  describe '#on_verification_failure' do
    before do
      allow(ar_client).to receive(:verify_repositories).and_raise(ArtifactRegistry::Client::UnavailableError)
    end

    it 'raises by default, so a subclass that wants to fail closed inherits it' do
      expect { service.parent_for(resource_id) }.to raise_error(ArtifactRegistry::Client::UnavailableError)
    end

    context 'when a subclass chooses to carry on without a parent' do
      let(:service_class) do
        Class.new(described_class) do
          def initialize(current_user:, organization:, resource_ids:)
            @current_user = current_user
            @organization = organization
            @resource_ids = resource_ids
          end

          def parent_for(resource_id)
            verified_ancestor_for(resource_id)
          end

          private

          attr_reader :resource_ids

          alias_method :submitted_resource_ids, :resource_ids

          def on_verification_failure(_error)
            Set.new
          end
        end
      end

      it 'names no parent instead of raising' do
        expect(service.parent_for(resource_id)).to be_nil
      end
    end
  end

  describe '#composite_identity_caller?' do
    let(:subclass) do
      Class.new(described_class) do
        def initialize(current_user:, organization:)
          @current_user = current_user
          @organization = organization
        end

        public :caller_in_organization?, :composite_identity_caller?
      end
    end

    let(:composite_user) { User.find(current_user.id).tap(&:composite_identity_enforced!) }

    it 'is false for a member of the organization' do
      expect(subclass.new(current_user: current_user, organization: organization).composite_identity_caller?)
        .to be(false)
    end

    it 'is true for a member acting through a composite identity, who is still a member', :aggregate_failures do
      service = subclass.new(current_user: composite_user, organization: organization)

      expect(service.composite_identity_caller?).to be(true)
      expect(service.caller_in_organization?).to be(true)
    end
  end

  describe '#submitted_resource_ids' do
    it 'is required of a subclass' do
      subclass = Class.new(described_class) do
        def initialize(organization:)
          @organization = organization
        end

        def candidates
          candidate_repository_ids
        end
      end

      expect { subclass.new(organization: organization).candidates }
        .to raise_error(NotImplementedError, /must implement #submitted_resource_ids/)
    end
  end

  describe '#candidate_repository_ids' do
    it 'is empty when the organization has no Artifact Registry namespace' do
      subclass = Class.new(described_class) do
        def initialize(organization:)
          @organization = organization
        end

        def candidates
          candidate_repository_ids
        end

        def submitted_resource_ids
          [Gitlab::Utils.uuid_v7]
        end
      end

      expect(subclass.new(organization: create(:organization)).candidates).to eq([])
    end
  end

  describe '#validation_error' do
    it 'refuses to format an empty list of errors' do
      subclass = Class.new(described_class) do
        def format_errors(errors)
          validation_error(errors)
        end
      end

      expect { subclass.new.format_errors([]) }
        .to raise_error(ArgumentError, 'validation_error needs at least one error')
    end
  end

  describe '#client' do
    it 'is required of a subclass' do
      subclass = Class.new(described_class) do
        def lookup_client
          client
        end
      end

      expect { subclass.new.lookup_client }.to raise_error(NotImplementedError, /must implement #client/)
    end
  end

  describe '#fallback_error_message' do
    it 'is required of a subclass that maps IAM failures' do
      subclass = Class.new(described_class) do
        def message_for(reason)
          iam_error_message(reason)
        end
      end

      expect { subclass.new.message_for(:permission_denied) }
        .to raise_error(NotImplementedError, /must implement #fallback_error_message/)
    end
  end

  describe 'verification batch size' do
    it 'covers the largest list a GraphQL argument accepts, so one AR call verifies any request' do
      expect(ArtifactRegistry::Guards::MAX_VERIFICATION_BATCH).to be >= Types::BaseArgument::MAX_ARRAY_SIZE
    end
  end
end

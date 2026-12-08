# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Security::Finding::RevertToDetected, feature_category: :vulnerability_management do
  include GraphqlHelpers

  let(:mutation) { described_class.new(object: nil, context: { current_user: current_user }, field: nil) }

  describe '#resolve' do
    let_it_be(:security_finding) { create(:security_finding, :with_finding_data) }
    let_it_be(:current_user) { create(:user) }
    let_it_be(:finding_uuid) { security_finding.uuid }
    let_it_be(:comment) { 'Revert to detected' }
    let_it_be(:mutation_input) { { uuid: security_finding.uuid.to_s, comment: comment } }
    let_it_be(:error_message) { 'dismissal failed' }
    let_it_be(:error_result) do
      ServiceResponse.error(message: error_message, reason: :unprocessable_entity)
    end

    let(:mutation) do
      graphql_mutation(
        :security_finding_revert_to_detected,
        mutation_input
      ) do
        <<~QL
           clientMutationId
           errors
           securityFinding {
             uuid
             description
             state
           }
        QL
      end
    end

    let(:mutation_response) { graphql_mutation_response(:security_finding_revert_to_detected) }
    let(:response_finding) { mutation_response['securityFinding'] }

    subject(:run_mutation) { post_graphql_mutation(mutation, current_user: current_user) }

    context 'when the user has access to vulnerability management' do
      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'when user does not have access to the project' do
        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'when no uuid is provided' do
        let_it_be(:mutation_input) { {} }

        let(:error_message) { graphql_errors.first['message'] }

        it 'raises an error' do
          run_mutation

          expect(error_message).to include('Expected value to not be null')
        end
      end

      context 'when the user has access to the project' do
        let_it_be(:expected_finding) do
          security_finding.slice(
            :uuid,
            :description
          ).merge('state' => 'DETECTED')
        end

        before do
          security_finding.project.add_maintainer(current_user)
        end

        context 'when the comment exceeds the maximum length' do
          let(:comment) { 'a' * (::Vulnerabilities::StateTransition::COMMENT_MAX_LENGTH + 1) }
          let(:mutation_input) { { uuid: security_finding.uuid.to_s, comment: comment } }

          it 'returns a validation error and does not write a state transition' do
            expect { run_mutation }.not_to change { Vulnerabilities::StateTransition.count }

            expect(graphql_errors).to include(a_hash_including('message' => include('too long')))
          end
        end

        shared_examples 'properly sets the security finding state' do
          it 'sets the security finding state to detected' do
            run_mutation

            expect(response_finding).to match(expected_finding)
            security_finding.reset
            expect(security_finding.state).to eq('detected')
          end
        end

        shared_examples 'properly sets the vulnerability state' do
          it 'sets the vulnerability state to detected' do
            run_mutation

            expect(vulnerability.state).to eq('detected')
          end
        end

        context 'when there is a dismissal feedback' do
          let_it_be(:dismissal_feedback) do
            create(:vulnerability_feedback,
              :dismissal,
              finding_uuid: security_finding.uuid,
              project: security_finding.project)
          end

          context 'when there is no vulnerability' do
            it_behaves_like 'properly sets the security finding state'
          end

          context 'when there is a vulnerability' do
            let_it_be_with_reload(:vulnerability) { create(:vulnerability, project: security_finding.project) }
            let_it_be(:vulnerability_finding) do
              create(:vulnerabilities_finding, vulnerability: vulnerability, uuid: finding_uuid)
            end

            it_behaves_like 'properly sets the security finding state'
            it_behaves_like 'properly sets the vulnerability state'

            context 'when vulnerability is in dismissed state' do
              before do
                vulnerability.update_columns(state: :dismissed, finding_id: vulnerability_finding.id)
              end

              it_behaves_like 'creating state transition record', :detected do
                let(:user) { current_user }
              end
            end

            context 'when the revert to detected fails' do
              before do
                allow_next_instance_of(::Vulnerabilities::RevertToDetectedService) do |service|
                  allow(service).to receive(:execute).and_return(error_result)
                end
              end

              it 'raises an error' do
                run_mutation

                expect(mutation_response['errors']).to match_array([error_message])
              end
            end
          end

          context 'when the revert to detected fails' do
            before do
              allow_next_instance_of(::VulnerabilityFeedback::DestroyService) do |service|
                allow(service).to receive(:execute).and_return(error_result)
              end
            end

            it 'raises an error' do
              run_mutation

              expect(mutation_response['errors']).to match_array([error_message])
            end
          end
        end

        context 'when there is no dismissal feedback' do
          context 'when there is no vulnerability' do
            it_behaves_like 'properly sets the security finding state'
          end

          context 'when there is a vulnerability' do
            let_it_be_with_reload(:vulnerability) { create(:vulnerability, project: security_finding.project) }
            let_it_be(:vulnerability_finding) do
              create(:vulnerabilities_finding, vulnerability: vulnerability, uuid: finding_uuid)
            end

            it_behaves_like 'properly sets the security finding state'
            it_behaves_like 'properly sets the vulnerability state'
          end
        end
      end
    end

    context 'when the security dashboard is not available to the user' do
      before do
        stub_licensed_features(security_dashboard: false)
      end

      it_behaves_like 'a mutation that returns a top-level access error'
    end
  end

  describe 'fine-grained token authorization' do
    let_it_be(:security_finding) { create(:security_finding, :with_finding_data) }
    let_it_be(:user) { create(:user, maintainer_of: security_finding.project) }
    let_it_be_with_reload(:vulnerability) { create(:vulnerability, project: security_finding.project) }
    let_it_be(:vulnerability_finding) do
      create(:vulnerabilities_finding, vulnerability: vulnerability, uuid: security_finding.uuid)
    end

    let(:boundary_object) { security_finding.project }
    let(:mutation_name) { :security_finding_revert_to_detected }
    let(:input_without_path) { { uuid: security_finding.uuid.to_s } }

    before do
      stub_licensed_features(security_dashboard: true)
      vulnerability.update_columns(state: :dismissed, finding_id: vulnerability_finding.id)
    end

    def observed_state
      vulnerability.reload.state
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :revert_vulnerability do
      let(:authz_mutation) do
        graphql_mutation(mutation_name, input_without_path.merge(project_path: boundary_object.full_path), 'errors')
      end

      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'a security finding mutation with an optional project path', :revert_vulnerability
  end
end

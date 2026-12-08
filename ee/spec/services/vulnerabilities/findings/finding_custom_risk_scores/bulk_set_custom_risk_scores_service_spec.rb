# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::Findings::FindingCustomRiskScores::BulkSetCustomRiskScoresService,
  feature_category: :vulnerability_management do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { create(:project) }
  let_it_be(:finding1) { create(:vulnerabilities_finding, project: project) }
  let_it_be(:finding2) { create(:vulnerabilities_finding, project: project) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  let(:risk_score) { 73.5 }

  before do
    stub_licensed_features(security_dashboard: true)
  end

  def execute(updates:, current_user: user)
    described_class.new(project: project, updates: updates, current_user: current_user).execute
  end

  def build_updates(uuids, score: risk_score)
    uuids.map { |uuid| { finding_uuid: uuid, risk_score: score } }
  end

  def stored_score(finding)
    Vulnerabilities::FindingCustomRiskScore.find_by(vulnerability_occurrence_id: finding.id)&.risk_score
  end

  describe '#execute' do
    context 'for success' do
      it 'creates a custom risk score normalized to 0.0-1.0' do
        result = nil

        expect { result = execute(updates: build_updates([finding1.uuid])) }
          .to change { Vulnerabilities::FindingCustomRiskScore.count }.by(1)

        expect(result).to be_success
        expect(result.payload).to eq(assigned: 1, removed: 0, skipped: 0, errors: [])
        expect(stored_score(finding1)).to eq(0.735)
      end

      it 'updates an existing custom risk score' do
        create(:vulnerability_finding_custom_risk_score, finding: finding1, project: project, risk_score: 0.1)

        expect { execute(updates: build_updates([finding1.uuid], score: 50)) }
          .not_to change { Vulnerabilities::FindingCustomRiskScore.count }

        expect(stored_score(finding1)).to eq(0.5)
      end

      it 'does not rewrite an unchanged custom risk score' do
        existing = create(:vulnerability_finding_custom_risk_score, finding: finding1, project: project,
          risk_score: 0.5, updated_at: 1.day.ago)

        expect { execute(updates: build_updates([finding1.uuid], score: 50)) }
          .not_to change { existing.reload.updated_at }
      end

      it 'deletes a custom risk score' do
        create(:vulnerability_finding_custom_risk_score, finding: finding1, project: project)

        result = nil

        expect { result = execute(updates: build_updates([finding1.uuid], score: nil)) }
          .to change { Vulnerabilities::FindingCustomRiskScore.count }.by(-1)

        expect(result.payload).to eq(assigned: 0, removed: 1, skipped: 0, errors: [])
      end

      where(:input, :stored) do
        0                  | 0.0
        100                | 1.0
        0.04               | 0.0
        1.05               | 0.011
        2.675              | 0.027
        42.25              | 0.423
        99.99              | 1.0
        Rational(147, 2)   | 0.735
        BigDecimal('73.45') | 0.735
      end

      with_them do
        it 'rounds to one decimal place before normalizing' do
          execute(updates: build_updates([finding1.uuid], score: input))

          expect(stored_score(finding1)).to eq(stored)
        end
      end

      it 'ignores missing findings' do
        result = nil

        expect { result = execute(updates: build_updates([finding1.uuid, 'missing'])) }
          .to change { Vulnerabilities::FindingCustomRiskScore.count }.by(1)

        expect(result.payload[:assigned]).to eq(1)
        expect(result.payload[:skipped]).to eq(1)
        expect(result.payload[:errors]).to contain_exactly(hash_including(uuid: 'missing', code: :not_found))
      end

      context 'with a non-canonical UUID' do
        where(:case_name, :format) do
          'upper case'  | ->(uuid) { uuid.upcase }
          'braced'      | ->(uuid) { "{#{uuid}}" }
          'no hyphens'  | ->(uuid) { uuid.delete('-') }
        end

        with_them do
          it 'updates the existing custom risk score' do
            create(:vulnerability_finding_custom_risk_score, finding: finding1, project: project, risk_score: 0.1)

            result = execute(updates: build_updates([format.call(finding1.uuid)], score: 50))

            expect(result.payload).to eq(assigned: 1, removed: 0, skipped: 0, errors: [])
            expect(stored_score(finding1)).to eq(0.5)
          end
        end
      end

      it 'returns empty for nil updates' do
        expect(execute(updates: nil).payload).to eq(assigned: 0, removed: 0, skipped: 0, errors: [])
      end

      it 'processes findings across multiple batches' do
        stub_const("#{described_class}::BATCH_SIZE", 1)

        result = execute(updates: build_updates([finding1.uuid, finding2.uuid]))

        expect(result.payload).to eq(assigned: 2, removed: 0, skipped: 0, errors: [])
        expect([stored_score(finding1), stored_score(finding2)]).to eq([0.735, 0.735])
      end

      context 'for empty batch branches' do
        it 'does not call delete when there are only upserts' do
          expect(Vulnerabilities::FindingCustomRiskScore).not_to receive(:by_finding_ids)

          execute(updates: build_updates([finding1.uuid]))
        end

        it 'does not call upsert when there are only deletes' do
          create(:vulnerability_finding_custom_risk_score, finding: finding1, project: project)

          expect(Vulnerabilities::FindingCustomRiskScore).not_to receive(:upsert_all)

          execute(updates: build_updates([finding1.uuid], score: nil))
        end
      end
    end

    context 'for conflicts' do
      it 'last write wins' do
        updates = [
          { finding_uuid: finding1.uuid, risk_score: 10 },
          { finding_uuid: finding1.uuid, risk_score: 20 }
        ]

        execute(updates: updates)

        expect(stored_score(finding1)).to eq(0.2)
      end

      it 'keeps the earlier valid entry when a later duplicate is invalid' do
        updates = [
          { finding_uuid: finding1.uuid, risk_score: 10 },
          { finding_uuid: finding1.uuid, risk_score: 150 }
        ]

        result = execute(updates: updates)

        expect(result.payload).to match(
          assigned: 1, removed: 0, skipped: 1,
          errors: [hash_including(uuid: finding1.uuid, code: :invalid_risk_score)]
        )
        expect(stored_score(finding1)).to eq(0.1)
      end

      it 'treats UUIDs that differ only in case as duplicates' do
        updates = [
          { finding_uuid: finding1.uuid, risk_score: 10 },
          { finding_uuid: finding1.uuid.upcase, risk_score: 20 }
        ]

        result = execute(updates: updates)

        expect(result.payload).to eq(assigned: 1, removed: 0, skipped: 0, errors: [])
        expect(stored_score(finding1)).to eq(0.2)
      end
    end

    context 'for validation errors' do
      where(:invalid) { [-0.1, 100.1, Float::NAN, Float::INFINITY, Complex(1, 1), '50', true] }

      with_them do
        it 'skips the update with an error' do
          result = execute(updates: build_updates([finding1.uuid], score: invalid))

          expect(result).to be_success
          expect(result.payload[:skipped]).to eq(1)
          expect(result.payload[:errors]).to contain_exactly(
            hash_including(uuid: finding1.uuid, code: :invalid_risk_score, message: include(invalid.inspect))
          )
          expect(stored_score(finding1)).to be_nil
        end
      end

      it 'returns the finding UUID as it was sent' do
        sent_uuid = finding1.uuid.upcase

        result = execute(updates: build_updates([sent_uuid], score: 150))

        expect(result.payload[:errors]).to contain_exactly(
          hash_including(uuid: sent_uuid, code: :invalid_risk_score)
        )
      end

      it 'counts an update without a finding UUID as skipped' do
        result = execute(updates: build_updates([nil]))

        expect(result.payload).to match(
          assigned: 0, removed: 0, skipped: 1,
          errors: [hash_including(uuid: nil, code: :not_found)]
        )
      end

      it 'returns error for foreign finding' do
        foreign = create(:vulnerabilities_finding, project: create(:project))

        result = execute(updates: build_updates([foreign.uuid]))

        expect(result.payload[:skipped]).to eq(1)
        expect(result.payload[:errors]).to contain_exactly(hash_including(uuid: foreign.uuid, code: :not_found))
      end

      it 'returns one error for a foreign finding sent in upper case' do
        foreign_project = create(:project)
        foreign = create(:vulnerabilities_finding, project: foreign_project)

        result = execute(updates: build_updates([foreign.uuid.upcase]))

        expect(result.payload).to match(
          assigned: 0, removed: 0, skipped: 1,
          errors: [hash_including(uuid: foreign.uuid.upcase, code: :not_found)]
        )
        expect(Vulnerabilities::FindingCustomRiskScore.where(project_id: foreign_project.id)).to be_empty
      end
    end

    context 'when a finding is deleted after the lookup' do
      it 'retries the batch and reports the deleted finding as not found' do
        deleted = create(:vulnerabilities_finding, project: project)
        calls = 0

        allow(Vulnerabilities::FindingCustomRiskScore).to receive(:upsert_all)
          .and_wrap_original do |original, *args, **kwargs|
            calls += 1
            next original.call(*args, **kwargs) if calls > 1

            Vulnerabilities::Finding.id_in(deleted.id).delete_all
            raise ActiveRecord::InvalidForeignKey
          end

        result = execute(updates: build_updates([finding1.uuid, deleted.uuid]))

        expect(result.payload).to match(
          assigned: 1, removed: 0, skipped: 1,
          errors: [hash_including(uuid: deleted.uuid, code: :not_found)]
        )
        expect(stored_score(finding1)).to eq(0.735)
      end

      it 'raises when the upsert fails again' do
        allow(Vulnerabilities::FindingCustomRiskScore).to receive(:upsert_all)
          .and_raise(ActiveRecord::InvalidForeignKey)

        expect { execute(updates: build_updates([finding1.uuid])) }
          .to raise_error(ActiveRecord::InvalidForeignKey)
      end
    end

    context 'for authorization' do
      let(:updates) { build_updates([finding1.uuid]) }

      it_behaves_like 'requires the granular vulnerability permission', :update_finding_custom_risk_score do
        let(:action) { execute(updates: updates) }
      end

      it 'allows a security manager' do
        security_manager = create(:user, security_manager_of: project)

        expect(execute(updates: updates, current_user: security_manager)).to be_success
      end

      it 'rejects unauthorized user' do
        expect { execute(updates: updates, current_user: create(:user)) }
          .to raise_error(Gitlab::Access::AccessDeniedError)
      end

      it 'rejects when feature disabled' do
        stub_feature_flags(vulnerability_finding_set_custom_risk_scores_api: false)

        expect { execute(updates: updates) }
          .to raise_error(Gitlab::Access::AccessDeniedError)
      end
    end
  end
end

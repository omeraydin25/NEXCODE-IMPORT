# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::ProjectConfiguration::DefinitionChecker, :aggregate_failures,
  feature_category: :dap_triggers do
  using RSpec::Parameterized::TableSyntax

  let(:definition) { Gitlab::Ai::DapFactory::Definition.current }

  def check(yaml)
    configuration = Gitlab::Ai::DapFactory::ProjectConfiguration::Parsers.parse("schema: 2\nname: D\n#{yaml}")
      .configuration

    described_class.new(configuration, definition).check
  end

  context 'with a factory that fits the definition' do
    let(:yaml) do
      <<~YAML
        status: { triage: Triage, plan: Plan, build: Build, review: Review, plan_approved: Approved }
        stages:
          triage: { enabled: true, checkpoint: true }
          plan: { enabled: true, checkpoint: true }
          build: { enabled: true, mark_merge_requests_ready: true }
          review: { enabled: true }
      YAML
    end

    it 'returns the configuration with the definition version' do
      result = check(yaml)

      expect(result).to be_valid
      expect(result.warnings).to be_empty
      expect(result.configuration.definition_version).to eq(definition.version)
    end
  end

  describe '.definition_for' do
    let(:old) { instance_double(Gitlab::Ai::DapFactory::Definition, version: 1) }
    let(:kept) { instance_double(Gitlab::Ai::DapFactory::Definition, version: 2) }
    let(:current) { instance_double(Gitlab::Ai::DapFactory::Definition, version: 3, minimum_version: 2) }

    before do
      allow(Gitlab::Ai::DapFactory::Definition).to receive_messages(current: current, all: [old, kept, current])
    end

    where(:version, :expected) do
      nil | :current
      1   | :current
      2   | :kept
      3   | :current
      9   | :current
    end

    with_them do
      it 'keeps the published version unless the current definition no longer supports it' do
        expect(described_class.definition_for(version)).to eq(public_send(expected))
      end
    end
  end

  it 'accepts a factory with no enabled stage' do
    expect(check('')).to be_valid
  end

  describe 'errors' do
    where(:yaml, :path, :code) do
      "stages: { build: { enabled: true, manual: true } }\n" | 'status.build' | :missing_status
      "status: { build: B }\nstages: { build: { enabled: true, checkpoint: true, " \
        "mark_merge_requests_ready: true } }\n" | 'stages.build.mark_merge_requests_ready' | :ready_with_checkpoint
      "status: { build: B, review: R }\nstages: { build: { enabled: true, checkpoint: true }, " \
        "review: { enabled: true, checkpoint: false } }\n" | 'stages.review.checkpoint' | :checkpoint_required
      "status: { verify: V }\nstages: { verify: { enabled: true } }\n" | 'stages.verify.manual' | :manual_required
      "status: { build: B }\nstages: { build: { enabled: true } }\n" | 'stages.build' | :no_next_stage
      "status: { plan: P }\nstages: { plan: { enabled: true, checkpoint: true } }\n" | 'stages.triage' |
        :target_stage_not_running
      "status: { build: S, review: s }\nstages: { build: { enabled: true }, review: { enabled: true } }\n" |
        'status.build' | :duplicate_status
      "status: { build: B, plan_approved: b }\nstages: { build: { enabled: true, checkpoint: true } }\n" |
        'status.plan_approved' | :plan_approved_is_stage_status
    end

    with_them do
      it 'returns the error and no configuration' do
        result = check(yaml)

        expect(result).not_to be_valid
        expect(result.configuration).to be_nil
        expect(result.errors).to include(have_attributes(path: path, code: code))
      end
    end
  end

  it 'reports a shared status on each stage that uses it' do
    result = check("status: { build: S, review: S }\nstages: { build: { enabled: true }, review: { enabled: true } }\n")

    expect(result.errors.select { |error| error.code == :duplicate_status }.map(&:path))
      .to contain_exactly('status.build', 'status.review')
  end

  it 'does not let a manual stage share the status of a stage that runs a flow' do
    result = check("status: { build: In dev, verify: in dev }\n" \
      "stages: { build: { enabled: true }, verify: { enabled: true, manual: true } }\n")

    expect(result.errors).to contain_exactly(
      have_attributes(path: 'status.build', code: :duplicate_status,
        message: format(s_('DapSoftwareFactory|%{stages} cannot share the status "%{status}", because %{stage} ' \
          'runs a flow. A stage that runs a flow must have its own status.'),
          stages: 'Build and Verify', status: 'In dev', stage: 'Build')),
      have_attributes(path: 'status.verify', code: :duplicate_status)
    )
  end

  it 'only asks Review to stop marking merge requests ready, because its checkpoint cannot be removed' do
    result = check("status: { review: R }\nstages: { review: { enabled: true, mark_merge_requests_ready: true } }\n")

    expect(result.errors).to contain_exactly(
      have_attributes(path: 'stages.review.mark_merge_requests_ready', code: :ready_with_checkpoint,
        message: format(s_('DapSoftwareFactory|%{stage} always has a checkpoint, so it cannot mark merge requests ' \
          'ready. Remove `mark_merge_requests_ready`.'), stage: 'Review'))
    )
  end

  it 'reports every fix Review needs at once when it turns off its checkpoint and marks merge requests ready' do
    result = check("status: { review: R }\n" \
      "stages: { review: { enabled: true, checkpoint: false, mark_merge_requests_ready: true } }\n")

    expect(result.errors.map(&:code)).to contain_exactly(:checkpoint_required, :ready_with_checkpoint)
  end

  it 'only asks a stage with no flow to be manual, whatever its flow settings' do
    result = check("status: { verify: V }\n" \
      "stages: { verify: { enabled: true, checkpoint: true, mark_merge_requests_ready: true } }\n")

    expect(result.errors.map(&:code)).to contain_exactly(:manual_required)
  end

  it 'lets manual stages share a status' do
    result = check("status: { verify: S, ship: S }\nstages: { verify: { enabled: true, manual: true }, " \
      "ship: { enabled: true, manual: true } }\n")

    expect(result).to be_valid
  end

  it 'does not need the target stage when the source stage is manual' do
    result = check("status: { plan: P }\nstages: { plan: { enabled: true, manual: true } }\n")

    expect(result).to be_valid
  end

  it 'does not compare `status.plan_approved` with a stage that has no status' do
    result = check("status: { plan_approved: A }\nstages: { build: { enabled: true, manual: true } }\n")

    expect(result.errors.map(&:code)).to contain_exactly(:missing_status)
  end

  it 'only asks stages with no flow to be manual when they share a status' do
    result = check("status: { verify: S, ship: S }\nstages: { verify: { enabled: true }, ship: { enabled: true } }\n")

    expect(result.errors.map(&:code)).to contain_exactly(:manual_required, :manual_required)
  end

  it 'names the stage and the setting in the message' do
    result = check("status: { verify: V }\nstages: { verify: { enabled: true } }\n")

    expect(result.errors.map(&:message)).to include(
      format(s_('DapSoftwareFactory|%{stage} has no flow in the Software Factory, so it must be manual. ' \
        'Set `%{setting}`, and remove any `flow`, `checkpoint`, `mark_merge_requests_ready` or `metadata` under it.'),
        stage: 'Verify', setting: 'stages.verify.manual: true'))
  end
end

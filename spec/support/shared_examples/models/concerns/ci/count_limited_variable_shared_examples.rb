# frozen_string_literal: true

# Requires `limit_owner`, the record holding the plan limits, and a
# `build_variable(**attrs)` helper returning an unsaved variable on that owner.
# Override `other_owner_variables` to add variables the count must ignore.
RSpec.shared_examples 'includes Ci::CountLimitedVariable concern' do |feature_flag:, limit_name:|
  # Outside the describe below, so a `let` in the `it_behaves_like` block can override it.
  let(:other_owner_variables) { [create(::Gitlab::Utils.param_key(described_class), key: 'OTHER')] }

  describe 'variable count limit' do
    subject(:variable) { build_variable(key: 'NEW') }

    let(:root_namespace) { limit_owner.root_ancestor }
    let(:count_limit_name) { limit_name }

    before do
      stub_feature_flags(ci_variable_count_limit_override: false)
      build_variable(key: 'EXISTING').save!
    end

    def set_limit(value)
      limit_owner.actual_limits.update!(count_limit_name => value)
    end

    def count_limit_log(**extra)
      hash_including('message' => 'CI variable count exceeds the plan limit', 'extra' => hash_including(**extra))
    end

    it 'is valid when the count stays within the limit' do
      set_limit(2)

      expect(variable).to be_valid
    end

    it 'is invalid when the owner already holds the limit' do
      set_limit(1)

      expect(variable).not_to be_valid
      expect(variable.errors[:base]).to include(
        'The number of CI/CD variables exceeds the limit of 1. ' \
          "For more information, see #{described_class.limits_doc_link}"
      )
    end

    it 'is valid when the limit is 0' do
      set_limit(0)

      expect(variable).to be_valid
    end

    it 'runs no variables query when the limit is 0' do
      set_limit(0)

      recorder = ActiveRecord::QueryRecorder.new { variable.send(:variable_count_within_limit) }

      expect(recorder.log).not_to include(a_string_including(%("#{described_class.table_name}")))
    end

    context 'with variables on other owners' do
      before do
        other_owner_variables
      end

      it 'is valid when the owner holds fewer than the limit' do
        set_limit(2)

        expect(variable).to be_valid
      end

      it 'logs the count of the owner only' do
        set_limit(1)

        allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
        expect(Gitlab::AppJsonLogger).to receive(:info).with(count_limit_log(count: 1))

        variable.valid?
      end
    end

    it 'does not check an existing variable' do
      stored = described_class.find_by!(key: 'EXISTING')
      set_limit(1)
      stored.value = 'changed'

      expect(stored).to be_valid
    end

    it 'logs the rejection' do
      set_limit(1)

      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
      expect(Gitlab::AppJsonLogger).to receive(:info).with({
        'class_name' => described_class.name,
        'message' => 'CI variable count exceeds the plan limit',
        'gl_root_namespace_id' => root_namespace.id,
        'extra' => {
          owner_type: limit_owner.class.name,
          owner_id: limit_owner.id,
          count: 1,
          limit: 1,
          override: false,
          over_limit: true,
          rejected: true
        }
      })

      variable.valid?
    end

    it 'logs the rejection once when the variable is validated again' do
      set_limit(1)

      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
      expect(Gitlab::AppJsonLogger).to receive(:info).with(count_limit_log(rejected: true)).once

      2.times { variable.valid? }
    end

    it 'does not read the feature flags when the count is within the limit' do
      set_limit(2)

      allow(Feature).to receive(:enabled?).and_call_original
      expect(Feature).not_to receive(:enabled?).with(feature_flag, any_args)
      expect(Feature).not_to receive(:enabled?).with(:ci_variable_count_limit_override, any_args)

      expect(variable).to be_valid
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(feature_flag => false)
        set_limit(1)
      end

      it 'is valid when the count exceeds the limit' do
        expect(variable).to be_valid
      end

      it 'logs the rejection it would make' do
        allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
        expect(Gitlab::AppJsonLogger).to receive(:info).with(count_limit_log(over_limit: true, rejected: false))

        variable.valid?
      end
    end

    context 'when the feature flag is enabled for another root namespace' do
      before do
        stub_feature_flags(feature_flag => create(:group))
        set_limit(1)
      end

      it 'is valid when the count exceeds the limit' do
        expect(variable).to be_valid
      end
    end

    context 'when the feature flag is enabled for the root namespace' do
      before do
        stub_feature_flags(feature_flag => root_namespace)
        set_limit(1)
      end

      it 'is invalid when the count exceeds the limit' do
        expect(variable).not_to be_valid
      end
    end

    context 'when the count limit override is enabled for the root namespace' do
      before do
        stub_feature_flags(ci_variable_count_limit_override: root_namespace)
        set_limit(1)
      end

      it 'is valid when the count exceeds the limit' do
        expect(variable).to be_valid
      end

      it 'logs the variable the override lets through' do
        allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
        expect(Gitlab::AppJsonLogger).to receive(:info).with(count_limit_log(override: true, rejected: false))

        variable.valid?
      end
    end

    context 'when the count limit override is enabled for another root namespace' do
      before do
        stub_feature_flags(ci_variable_count_limit_override: create(:group))
        set_limit(1)
      end

      it 'is invalid when the count exceeds the limit' do
        expect(variable).not_to be_valid
      end
    end

    context 'when only the size limit override is enabled for the root namespace' do
      before do
        stub_feature_flags(ci_pipeline_variable_limits_override: root_namespace)
        set_limit(1)
      end

      it 'is invalid when the count exceeds the limit' do
        expect(variable).not_to be_valid
      end
    end

    context 'when no limit owner is reachable' do
      it 'enforces nothing rather than raising' do
        detached = described_class.new(key: 'KEY', value: 'value')

        expect { detached.valid? }.not_to raise_error
      end
    end
  end
end

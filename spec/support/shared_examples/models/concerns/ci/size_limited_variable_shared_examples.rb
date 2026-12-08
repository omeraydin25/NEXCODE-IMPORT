# frozen_string_literal: true

# Requires `limit_owner`, the record holding the plan limits, and a
# `build_variable(**attrs)` helper returning an unsaved variable on that owner.
RSpec.shared_examples 'includes Ci::SizeLimitedVariable concern' do |feature_flag:|
  describe 'value size limit' do
    subject(:variable) { build_variable(key: 'KEY', value: 'a' * 100) }

    let(:root_namespace) { limit_owner.root_ancestor }

    before do
      stub_feature_flags(ci_pipeline_variable_limits_override: false)
    end

    def set_limits(**limits)
      limit_owner.actual_limits.update!(**limits)
    end

    def size_limit_log(**extra)
      hash_including('extra' => hash_including(**extra))
    end

    it 'is valid when the value is within the limit' do
      set_limits(ci_variable_value_size: 100)

      expect(variable).to be_valid
    end

    it 'is invalid when the value exceeds the limit' do
      set_limits(ci_variable_value_size: 99)

      expect(variable).not_to be_valid
      expect(variable.errors[:base]).to include(
        'Value for variable KEY exceeds the 99 B limit. ' \
          "For more information, see #{described_class.limits_doc_link}"
      )
    end

    it 'is valid when the limit is 0' do
      set_limits(ci_variable_value_size: 0)

      expect(variable).to be_valid
    end

    it 'measures bytes rather than characters' do
      set_limits(ci_variable_value_size: 3)
      variable.value = 'ü' * 2

      expect(variable).not_to be_valid
    end

    context 'with a file type variable' do
      before do
        variable.variable_type = :file
      end

      it 'reads the file limit rather than the env_var limit' do
        set_limits(ci_variable_value_size: 1, ci_variable_file_value_size: 100)

        expect(variable).to be_valid
      end

      it 'is invalid when the value exceeds the file limit' do
        set_limits(ci_variable_value_size: 1_000, ci_variable_file_value_size: 99)

        expect(variable).not_to be_valid
        expect(variable.errors[:base]).to include(
          'Value for variable KEY exceeds the 99 B limit. ' \
            "For more information, see #{described_class.limits_doc_link}"
        )
      end
    end

    context 'with an invalid key' do
      it 'reports the key error and does not echo the key back' do
        set_limits(ci_variable_value_size: 1)
        variable.key = 'not a valid key'

        expect(variable).not_to be_valid
        expect(variable.errors[:base]).to be_empty
        expect(variable.errors[:key]).to be_present
      end
    end

    context 'with a stored oversized value' do
      # Saved before the limit is in place, then reloaded, as a real request
      # loads a grandfathered record.
      let!(:stored_id) { variable.tap(&:save!).id }
      let(:stored) { described_class.find(stored_id) }

      before do
        set_limits(ci_variable_value_size: 10)
      end

      it 'stays valid when the value is re-assigned unchanged' do
        stored.value = 'a' * 100

        expect(stored).to be_valid
      end

      it 'stays valid when only the key changes' do
        stored.key = 'RENAMED'

        expect(stored).to be_valid
      end

      it 'is invalid when the value is edited and still over the limit' do
        stored.value = 'b' * 100

        expect(stored).not_to be_valid
      end

      it 'is valid when the value is reduced below the limit' do
        stored.value = 'b'

        expect(stored).to be_valid
      end
    end

    context 'when the variable type changes' do
      let!(:stored_id) do
        variable.variable_type = :file
        variable.tap(&:save!).id
      end

      let(:stored) { described_class.find(stored_id) }

      before do
        set_limits(ci_variable_value_size: 10, ci_variable_file_value_size: 1_000)
      end

      it 'checks the value against the limit for the new type' do
        stored.variable_type = :env_var

        expect(stored).not_to be_valid
        expect(stored.errors[:base]).to include(a_string_including('exceeds the 10 B limit'))
      end

      it 'stays valid while the type is unchanged' do
        expect(stored).to be_valid
      end
    end

    it 'logs the rejection' do
      set_limits(ci_variable_value_size: 99)

      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
      expect(Gitlab::AppJsonLogger).to receive(:info).with({
        'class_name' => described_class.name,
        'message' => 'CI variable value exceeds the plan size limit',
        'gl_root_namespace_id' => root_namespace.id,
        'extra' => {
          owner_type: limit_owner.class.name,
          owner_id: limit_owner.id,
          variable_type: 'env_var',
          value_size: 100,
          plan_limit: 99,
          limit: 99,
          override: false,
          over_limit: true,
          rejected: true
        }
      })

      variable.valid?
    end

    it 'logs the rejection once when the same value is validated again' do
      set_limits(ci_variable_value_size: 99)

      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
      expect(Gitlab::AppJsonLogger).to receive(:info).with(size_limit_log(rejected: true)).once

      2.times { variable.valid? }
    end

    it 'logs again when the value changes' do
      set_limits(ci_variable_value_size: 99)

      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
      expect(Gitlab::AppJsonLogger).to receive(:info).with(size_limit_log(rejected: true)).twice

      variable.valid?
      variable.value = 'a' * 101
      variable.valid?
    end

    it 'does not read the feature flags when the value is within the limit' do
      set_limits(ci_variable_value_size: 100)

      allow(Feature).to receive(:enabled?).and_call_original
      expect(Feature).not_to receive(:enabled?).with(feature_flag, any_args)
      expect(Feature).not_to receive(:enabled?).with(:ci_pipeline_variable_limits_override, any_args)

      expect(variable).to be_valid
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(feature_flag => false)
        set_limits(ci_variable_value_size: 99)
      end

      it 'is valid when the value exceeds the limit' do
        expect(variable).to be_valid
      end

      it 'logs the rejection it would make' do
        allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
        expect(Gitlab::AppJsonLogger).to receive(:info)
          .with(size_limit_log(over_limit: true, rejected: false, limit: 99))

        variable.valid?
      end
    end

    context 'when the feature flag is enabled for another root namespace' do
      before do
        stub_feature_flags(feature_flag => create(:group))
        set_limits(ci_variable_value_size: 99)
      end

      it 'is valid when the value exceeds the limit' do
        expect(variable).to be_valid
      end
    end

    context 'when the feature flag is enabled for the root namespace' do
      before do
        stub_feature_flags(feature_flag => root_namespace)
        set_limits(ci_variable_value_size: 99)
      end

      it 'is invalid when the value exceeds the limit' do
        expect(variable).not_to be_valid
      end
    end

    context 'when the limits override is enabled for the root namespace' do
      before do
        stub_const('Ci::PipelineVariableItem::OVERRIDE_FILE_VALUE_SIZE', 150)
        stub_feature_flags(ci_pipeline_variable_limits_override: root_namespace)
        set_limits(ci_variable_value_size: 10, ci_variable_file_value_size: 10)
      end

      it 'is valid when a file type value is within the override limit' do
        variable.variable_type = :file

        expect(variable).to be_valid
      end

      it 'logs the value the override lets through' do
        variable.variable_type = :file

        allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
        expect(Gitlab::AppJsonLogger).to receive(:info).with(size_limit_log(
          plan_limit: 10, limit: 150, override: true, over_limit: false, rejected: false
        ))

        variable.valid?
      end

      it 'is invalid when a file type value exceeds the override limit' do
        variable.variable_type = :file
        variable.value = 'a' * 151

        expect(variable).not_to be_valid
        expect(variable.errors[:base]).to include(a_string_including('exceeds the 150 B limit'))
      end

      it 'keeps the plan limit for an env_var type value' do
        expect(variable).not_to be_valid
        expect(variable.errors[:base]).to include(a_string_including('exceeds the 10 B limit'))
      end
    end

    context 'when the limits override is enabled for another root namespace' do
      before do
        stub_const('Ci::PipelineVariableItem::OVERRIDE_FILE_VALUE_SIZE', 150)
        stub_feature_flags(ci_pipeline_variable_limits_override: create(:group))
        set_limits(ci_variable_file_value_size: 10)
        variable.variable_type = :file
      end

      it 'is invalid when a file type value exceeds the plan limit' do
        expect(variable).not_to be_valid
      end
    end

    context 'when no limit owner is reachable' do
      it 'enforces nothing rather than raising' do
        detached = described_class.new(key: 'KEY', value: 'a' * 100)

        expect { detached.valid? }.not_to raise_error
      end
    end
  end
end

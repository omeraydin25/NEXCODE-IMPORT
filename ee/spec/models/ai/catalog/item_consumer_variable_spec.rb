# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::ItemConsumerVariable, feature_category: :runner_execution do
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: project) }

  subject(:variable) { build(:ai_catalog_item_consumer_variable, item_consumer: item_consumer) }

  describe 'associations' do
    it { is_expected.to belong_to(:item_consumer).class_name('Ai::Catalog::ItemConsumer').required }
    it { is_expected.to belong_to(:project).optional }
    it { is_expected.to belong_to(:group).optional }
  end

  describe 'validations' do
    it { is_expected.to be_valid }

    it 'rejects a value larger than 16 KB that is within 10,000 characters' do
      unmasked = build(:ai_catalog_item_consumer_variable, :unmasked, item_consumer: item_consumer, value: 'é' * 9_000)

      expect(unmasked).not_to be_valid
      expect(unmasked.errors[:value]).to include(a_string_starting_with('is too large'))
    end

    it { is_expected.to validate_presence_of(:key) }
    it { is_expected.to validate_length_of(:key).is_at_most(255).with_message('must be 255 characters or fewer') }
    it { is_expected.to validate_presence_of(:value).with_message('cannot be blank') }

    it 'limits the value to 10,000 characters' do
      expect(variable).to validate_length_of(:value).is_at_most(10_000)
        .with_message('must be 10,000 characters or fewer')
    end

    it { is_expected.to allow_values('A', 'FOO_bar1', '_X').for(:key) }

    it 'rejects keys with characters other than letters, digits and underscores' do
      expect(variable).not_to allow_values('1A', 'FOO-BAR', 'FOO BAR', 'FOO$').for(:key)
        .with_message("can contain only letters, digits, and '_'.")
    end

    it 'rejects keys reserved for CI, the runner and the flow workload' do
      expect(variable).not_to allow_values(
        'CI_JOB_TOKEN', 'GITLAB_TOKEN', 'gitlab_oauth_token', 'DUO_WORKFLOW_SERVICE_SERVER', 'GIT_CONFIG_COUNT',
        'AI_FLOW_CONTEXT', 'AGENT_PLATFORM_MODEL_METADATA', 'FF_GIT_URLS_WITHOUT_TOKENS', 'GLAB_CONFIG_DIR',
        'GET_SOURCES_ATTEMPTS', 'LOG_LEVEL', 'ORBIT_DATA_DIR', 'LD_PRELOAD', 'PATH', 'HOME', 'BASH_ENV',
        'https_proxy', 'SSL_CERT_FILE', 'NODE_EXTRA_CA_CERTS', 'NODE_OPTIONS', 'TMPDIR', 'KUBERNETES_POD_ANNOTATIONS',
        'RUNNER_SCRIPT_TIMEOUT', 'NPM_CONFIG_REGISTRY', 'npm_config_cache', 'SHELLOPTS', 'PYTHONPATH', 'PERL5OPT',
        'RUBYOPT', 'JAVA_TOOL_OPTIONS', 'GCONV_PATH', 'PERL5LIB', 'RUBYLIB', 'PYTHONHOME', 'PERLLIB',
        '_JAVA_OPTIONS', 'JDK_JAVA_OPTIONS', 'PYTHONUSERBASE', 'APT_CONFIG', 'OPENSSL_CONF', 'OPENSSL_MODULES',
        'OPENSSL_ENGINES'
      ).for(:key).with_message('is reserved by GitLab. Use a different name')
    end

    it { is_expected.to allow_values('MY_GITLAB_TOKEN', 'GITHUB_TOKEN', 'CIRCLE_TOKEN').for(:key) }

    it 'requires the key to be unique per item consumer' do
      create(:ai_catalog_item_consumer_variable, item_consumer: item_consumer, key: 'TOKEN')
      duplicate = build(:ai_catalog_item_consumer_variable, item_consumer: item_consumer, key: 'TOKEN')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:key]).to include('is already used by a variable of this flow')
    end

    it 'allows the same key on another item consumer' do
      create(:ai_catalog_item_consumer_variable, item_consumer: item_consumer, key: 'TOKEN')
      other_consumer = create(:ai_catalog_item_consumer, :for_flow, project: create(:project))
      other = build(:ai_catalog_item_consumer_variable, item_consumer: other_consumer, key: 'TOKEN')

      expect(other).to be_valid
    end

    context 'when masked' do
      it 'rejects values CI cannot mask' do
        variable.value = 'short'

        expect(variable).not_to be_valid
        expect(variable.errors[:value])
          .to include('cannot be masked because it must have at least 8 characters and no spaces')
      end

      it 'rejects values with spaces' do
        variable.value = 'has a space in it'

        expect(variable).not_to be_valid
      end

      it 'accepts values with characters that CI masks in raw variables' do
        variable.value = 'tok!#$%^&*en'

        expect(variable).to be_valid
      end

      it 'reports only that a blank value is missing' do
        variable.value = ''

        expect(variable).not_to be_valid
        expect(variable.errors[:value]).not_to include(a_string_including('cannot be masked'))
      end
    end

    context 'when not masked' do
      subject(:variable) { build(:ai_catalog_item_consumer_variable, :unmasked, item_consumer: item_consumer) }

      it 'accepts any value' do
        expect(variable.value).to include(' ')
        expect(variable).to be_valid
      end
    end

    context 'when a masked variable is made visible' do
      let_it_be_with_reload(:masked_variable) do
        create(:ai_catalog_item_consumer_variable, item_consumer: item_consumer, value: 'secret-value-1')
      end

      it 'requires the value to be entered again' do
        masked_variable.masked = false

        expect(masked_variable).not_to be_valid
        expect(masked_variable.errors[:value]).to include('must be entered again to make the variable visible')
      end

      it 'accepts a new value' do
        masked_variable.assign_attributes(masked: false, value: 'new plain value')

        expect(masked_variable).to be_valid
      end

      it 'accepts the same value entered again' do
        masked_variable.assign_attributes(masked: false, value: 'secret-value-1')

        expect(masked_variable).to be_valid
      end
    end
  end

  describe 'sharding key' do
    it { is_expected.to populate_sharding_key(:project_id).with(project.id) }

    context 'with a group item consumer' do
      let_it_be(:group_consumer) { create(:ai_catalog_item_consumer, :parent_item_consumer) }

      subject { build(:ai_catalog_item_consumer_variable, item_consumer: group_consumer) }

      it { is_expected.to populate_sharding_key(:group_id).with(group_consumer.group_id) }
    end

    it 'copies project_id from a project item consumer' do
      variable.save!

      expect(variable.project_id).to eq(project.id)
      expect(variable.group_id).to be_nil
    end

    it 'copies group_id from a group item consumer' do
      group_consumer = create(:ai_catalog_item_consumer, :parent_item_consumer)
      group_variable = create(:ai_catalog_item_consumer_variable, item_consumer: group_consumer)

      expect(group_variable.group_id).to eq(group_consumer.group_id)
      expect(group_variable.project_id).to be_nil
    end
  end

  describe 'scopes' do
    let_it_be(:project_variable) { create(:ai_catalog_item_consumer_variable, item_consumer: item_consumer) }
    let_it_be(:group_consumer) { create(:ai_catalog_item_consumer, :parent_item_consumer) }
    let_it_be(:group_variable) { create(:ai_catalog_item_consumer_variable, item_consumer: group_consumer) }

    it '.for_project returns the project variables' do
      expect(described_class.for_project(project.id)).to contain_exactly(project_variable)
    end

    it '.for_group returns the group variables' do
      expect(described_class.for_group(group_consumer.group_id)).to contain_exactly(group_variable)
    end

    it '.for_item_consumer returns the item consumer variables' do
      expect(described_class.for_item_consumer(group_consumer)).to contain_exactly(group_variable)
    end
  end

  describe 'deletion', :aggregate_failures do
    let_it_be(:other_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: create(:project)) }

    def create_pair(consumer, **attributes)
      create(:ai_catalog_item_consumer_variable, item_consumer: consumer, key: 'TOKEN', **attributes)
      create(:ai_catalog_item_consumer_variable, item_consumer: other_consumer, key: 'TOKEN')
    end

    it 'removes the variables of a deleted item consumer only' do
      consumer = create(:ai_catalog_item_consumer, :for_flow, project: project)
      survivor = create_pair(consumer)

      expect { consumer.delete }.to change { described_class.count }.by(-1)
      expect(survivor.reload).to be_present
    end

    it 'removes the variables of a deleted project through their own project_id' do
      doomed_project = create(:project)
      survivor = create_pair(item_consumer, project: doomed_project)

      expect { doomed_project.delete }.to change { described_class.count }.by(-1)
      expect(item_consumer.reload).to be_present
      expect(survivor.reload).to be_present
    end

    it 'removes the variables of a deleted group through their own group_id' do
      consumer = create(:ai_catalog_item_consumer, :parent_item_consumer)
      doomed_group = create(:group)
      survivor = create_pair(consumer, group: doomed_group)

      expect { doomed_group.delete }.to change { described_class.count }.by(-1)
      expect(consumer.reload).to be_present
      expect(survivor.reload).to be_present
    end
  end

  describe '#key=' do
    it 'strips surrounding whitespace' do
      variable.key = '  TOKEN  '

      expect(variable.key).to eq('TOKEN')
    end
  end

  describe 'encryption', :aggregate_failures do
    it 'encrypts the value at rest' do
      variable.update!(value: 'secret-value-1')

      raw = described_class.connection.select_value(
        "SELECT value::text FROM ai_catalog_item_consumer_variables WHERE id = #{variable.id}"
      )

      expect(raw).not_to include('secret-value-1')
      expect(variable.reload.value).to eq('secret-value-1')
    end
  end

  describe '#to_hash_variable' do
    it 'returns a masked raw CI variable' do
      variable.key = 'TOKEN'
      variable.value = 'secret-value-1'

      expect(variable.to_hash_variable).to eq(
        key: 'TOKEN', value: 'secret-value-1', public: false, masked: true, raw: true
      )
    end
  end
end

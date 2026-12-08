# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApplicationSetting, feature_category: :shared do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- application settings specs mutate instance AI settings stored on the default organization

  subject(:setting) { described_class.create_from_defaults }

  describe 'validations' do
    describe 'elasticsearch', feature_category: :global_search do
      it 'validates elasticsearch_worker_number_of_shards' do
        is_expected.to validate_numericality_of(:elasticsearch_worker_number_of_shards).only_integer.is_greater_than(0)
          .is_less_than_or_equal_to(Elastic::ProcessBookkeepingService::SHARDS_MAX)
      end

      it { is_expected.not_to allow_value(nil).for(:elasticsearch_worker_number_of_shards) }

      it 'validates elasticsearch_indexed_file_size_limit_kb' do
        is_expected.to validate_numericality_of(:elasticsearch_indexed_file_size_limit_kb)
          .only_integer.is_greater_than(0)
      end

      it { is_expected.not_to allow_value(nil).for(:elasticsearch_indexed_file_size_limit_kb) }

      it 'validates elasticsearch_indexing_timeout_minutes' do
        is_expected.to validate_numericality_of(:elasticsearch_indexing_timeout_minutes).only_integer.is_greater_than(0)
      end

      it { is_expected.not_to allow_value(nil).for(:elasticsearch_indexing_timeout_minutes) }

      it 'validates elasticsearch_indexed_field_length_limit' do
        is_expected.to validate_numericality_of(:elasticsearch_indexed_field_length_limit)
          .only_integer.is_greater_than_or_equal_to(0)
      end

      it { is_expected.not_to allow_value(nil).for(:elasticsearch_indexed_field_length_limit) }

      it { is_expected.to validate_numericality_of(:elasticsearch_max_bulk_size_mb).only_integer.is_greater_than(0) }
      it { is_expected.not_to allow_value(nil).for(:elasticsearch_max_bulk_size_mb) }

      it 'validates elasticsearch_max_bulk_concurrency' do
        is_expected.to validate_numericality_of(:elasticsearch_max_bulk_concurrency)
          .only_integer.is_greater_than(0)
      end

      it { is_expected.not_to allow_value(nil).for(:elasticsearch_max_bulk_concurrency) }

      it 'validates elasticsearch_client_request_timeout' do
        is_expected.to validate_numericality_of(:elasticsearch_client_request_timeout)
          .only_integer.is_greater_than_or_equal_to(0)
      end

      it { is_expected.to allow_value(2).for(:elasticsearch_max_code_indexing_concurrency) }
      it { is_expected.to allow_value(0).for(:elasticsearch_max_code_indexing_concurrency) }
      it { is_expected.not_to allow_value(-1).for(:elasticsearch_max_code_indexing_concurrency) }
      it { is_expected.not_to allow_value(nil).for(:elasticsearch_max_code_indexing_concurrency) }
      it { is_expected.not_to allow_value(1.1).for(:elasticsearch_max_code_indexing_concurrency) }

      it { is_expected.to allow_value(30).for(:elasticsearch_client_request_timeout) }
      it { is_expected.to allow_value(0).for(:elasticsearch_client_request_timeout) }
      it { is_expected.not_to allow_value(nil).for(:elasticsearch_client_request_timeout) }

      it { is_expected.to allow_value(30).for(:elasticsearch_retry_on_failure) }
      it { is_expected.to allow_value(0).for(:elasticsearch_retry_on_failure) }
      it { is_expected.not_to allow_value(-1).for(:elasticsearch_retry_on_failure) }
      it { is_expected.not_to allow_value(nil).for(:elasticsearch_retry_on_failure) }

      it { is_expected.to allow_value('').for(:elasticsearch_username) }
      it { is_expected.to allow_value('a' * 255).for(:elasticsearch_username) }
      it { is_expected.not_to allow_value('a' * 256).for(:elasticsearch_username) }

      describe 'elasticsearch_prefix validation' do
        it { is_expected.to allow_value('gitlab').for(:elasticsearch_prefix) }
        it { is_expected.to allow_value('custom-prefix').for(:elasticsearch_prefix) }
        it { is_expected.to allow_value('my_prefix').for(:elasticsearch_prefix) }
        it { is_expected.to allow_value('prefix123').for(:elasticsearch_prefix) }
        it { is_expected.to allow_value('a').for(:elasticsearch_prefix) }
        it { is_expected.to allow_value('1').for(:elasticsearch_prefix) }
        it { is_expected.to allow_value('a1b2c3').for(:elasticsearch_prefix) }

        it { is_expected.not_to allow_value('').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value(nil).for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('Prefix').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('-prefix').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('prefix-').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('_prefix').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('prefix_').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('prefix with spaces').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value(' prefix').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('prefix ').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('prefix@special').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('prefix.dot').for(:elasticsearch_prefix) }
        it { is_expected.not_to allow_value('a' * 101).for(:elasticsearch_prefix) }
      end

      describe 'elasticsearch_aws_role_arn validation' do
        let(:field) { 'elasticsearch_aws_role_arn' }

        let(:es_settings) { setting.elasticsearch }

        it { is_expected.to allow_value(es_settings.merge(field => nil)).for(:elasticsearch) }
        it { is_expected.to allow_value(es_settings.merge(field => '')).for(:elasticsearch) }
        it { is_expected.to allow_value(es_settings.merge(field => 'string')).for(:elasticsearch) }

        it { is_expected.not_to allow_value(es_settings.merge(field => 1)).for(:elasticsearch) }
      end

      describe 'default_search_scope validation' do
        let(:setting) { build(:application_setting) }

        it 'allows blobs scope on EE' do
          setting.default_search_scope = 'blobs'

          expect(setting).to be_valid
        end

        it 'allows all CE scopes on EE' do
          %w[merge_requests milestones projects groups snippet_titles users work_items].each do |scope|
            setting.default_search_scope = scope

            expect(setting).to be_valid, "expected #{scope} to be valid on EE"
          end
        end
      end
    end

    context 'when validating elasticsearch_url', feature_category: :global_search do
      where(:elasticsearch_url, :is_valid) do
        "http://es.localdomain" | true
        "https://es.localdomain" | true
        "http://es.localdomain, https://es.localdomain " | true
        "http://10.0.0.1" | true
        "https://10.0.0.1" | true
        "http://10.0.0.1, https://10.0.0.1" | true
        "http://localhost" | true
        "http://127.0.0.1" | true

        "es.localdomain" | false
        "10.0.0.1" | false
        "http://es.localdomain, es.localdomain" | false
        "http://es.localdomain, 10.0.0.1" | false
        "this_isnt_a_url" | false
        "http://localhost:9200,http:/localhost:9201" | false
      end

      with_them do
        specify do
          setting.elasticsearch_url = elasticsearch_url

          expect(setting.valid?).to eq(is_valid)
        end
      end

      context 'when outbound requests are blocked except for allowlist' do
        let(:blocked_domain_url) { 'http://blocked-domain.com' }
        let(:allowed_domain_url) { 'http://allowed-domain.com' }
        let(:allow_list) { ['allowed-domain.com'] }

        before do
          stub_application_setting(outbound_local_requests_whitelist: allow_list)
          stub_application_setting(diagramsnet_enabled: false)
          stub_application_setting(update_runner_versions_enabled: false)
          stub_application_setting(help_page_documentation_base_url: '')
          stub_application_setting(deny_all_requests_except_allowed: true)
        end

        it 'fails validation when elasticsearch_url is not in the outbound local requests allowlist' do
          setting.elasticsearch_url = blocked_domain_url

          expect(setting).not_to be_valid
          expect(setting.errors[:elasticsearch_url]).to include('only supports valid HTTP(S) URLs.')
        end

        it 'passes validation when elasticsearch_url is in the outbound local requests allowlist' do
          setting.elasticsearch_url = allowed_domain_url

          expect(setting).to be_valid
        end

        it 'verifies that UrlBlocker.validate! is called with the correct allowlist parameter' do
          setting.elasticsearch_url = allowed_domain_url
          expect(Gitlab::HTTP_V2::UrlBlocker)
            .to receive(:validate!)
            .with(URI.parse(allowed_domain_url), anything)

          setting.validate
        end
      end
    end

    describe 'zoekt_indexing_timeout' do
      where(:zoekt_indexing_timeout, :is_valid) do
        '1m'    | true
        '2h'    | true
        '30d'   | true
        '1.5h'  | false
        '0'     | false
        '00'    | false
        '30D'   | false
        '5x'    | false
        '5mm'   | false
        '5md'   | false
        '0m'    | false
        '01d'   | false
        '5'     | false
        'm'     | false
        '1m '   | false
        ' 1m'   | false
      end

      with_them do
        specify do
          setting.zoekt_indexing_timeout = zoekt_indexing_timeout

          expect(setting.valid?).to eq(is_valid)
        end
      end
    end

    describe 'zoekt_indexed_file_size_limit' do
      where(:zoekt_indexed_file_size_limit, :is_valid) do
        '5B'    | true
        '1kb'   | true
        '2mb'   | true
        '3gb'   | true
        '1KB'   | true
        '20MB'  | true
        '3GB'   | true
        '05mb'  | false
        '0.5mb' | false
        '5.0kb' | false
        '2XY'   | false
        '20'    | false
        'GB'    | false
        '0mb'   | false
      end

      with_them do
        specify do
          setting.zoekt_indexed_file_size_limit = zoekt_indexed_file_size_limit

          expect(setting.valid?).to eq(is_valid)
        end
      end
    end

    describe 'zoekt_rollout_retry_interval' do
      where(:zoekt_rollout_retry_interval, :is_valid) do
        '1m'    | true
        '2h'    | true
        '30d'   | true
        '0'     | true
        '1.5h'  | false
        '00'    | false
        '30D'   | false
        '5x'    | false
        '5mm'   | false
        '5md'   | false
        '0m'    | false
        '01d'   | false
        '5'     | false
        'm'     | false
        '1m '   | false
        ' 1m'   | false
      end

      with_them do
        specify do
          setting.zoekt_rollout_retry_interval = zoekt_rollout_retry_interval

          expect(setting.valid?).to eq(is_valid)
        end
      end
    end

    describe 'zoekt_trigram_max' do
      it { is_expected.to validate_numericality_of(:zoekt_trigram_max).only_integer.is_greater_than(0) }
    end

    describe 'zoekt_initial_indexing_limit' do
      it 'is an integer from 1 to MAX_INITIAL_INDEXING_LIMIT' do
        is_expected.to validate_numericality_of(:zoekt_initial_indexing_limit).only_integer.is_greater_than(0)
          .is_less_than_or_equal_to(Search::Zoekt::Settings::MAX_INITIAL_INDEXING_LIMIT)
      end
    end
  end

  describe 'elasticsearch licensing', feature_category: :global_search do
    before do
      setting.elasticsearch_search = true
      setting.elasticsearch_indexing = true
    end

    def expect_is_es_licensed
      expect(License).to receive(:feature_available?).with(:elastic_search).at_least(:once)
    end

    it 'disables elasticsearch when unlicensed' do
      expect_is_es_licensed.and_return(false)

      expect(setting.elasticsearch_indexing?).to be_falsy
      expect(setting.elasticsearch_indexing).to be_falsy
      expect(setting.elasticsearch_search?).to be_falsy
      expect(setting.elasticsearch_search).to be_falsy
    end

    it 'enables elasticsearch when licensed' do
      expect_is_es_licensed.and_return(true)

      expect(setting.elasticsearch_indexing?).to be_truthy
      expect(setting.elasticsearch_indexing).to be_truthy
      expect(setting.elasticsearch_search?).to be_truthy
      expect(setting.elasticsearch_search).to be_truthy
    end

    it 'enables elasticsearch through usage ping features' do
      stub_usage_ping_features(true)
      allow(License).to receive(:current).and_return(nil)

      expect(setting.elasticsearch_indexing?).to be_truthy
      expect(setting.elasticsearch_indexing).to be_truthy
      expect(setting.elasticsearch_search?).to be_truthy
      expect(setting.elasticsearch_search).to be_truthy
    end
  end

  describe '#elasticsearch_enabled_groups', feature_category: :global_search do
    let_it_be(:group) { create(:group) }
    let_it_be(:group2) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }

    context 'when limited indexing is disabled' do
      it 'returns all groups' do
        expect(setting.elasticsearch_enabled_groups).to contain_exactly(group, group2, sub_group)
      end
    end

    context 'when limited indexing is enabled' do
      before do
        stub_ee_application_setting(elasticsearch_limit_indexing: true)
        create(:elasticsearch_indexed_namespace, namespace: group)
      end

      it 'returns all group and subgroups of the elastic enabled group' do
        expect(setting.elasticsearch_enabled_groups).to contain_exactly(group, sub_group)
      end
    end
  end

  describe '#elasticsearch_enabled_projects', feature_category: :global_search do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:sub_project) { create(:project, group: sub_group) }
    let_it_be(:project2) { create(:project) }

    context 'when limited indexing is disabled' do
      it 'returns all projects' do
        expect(setting.elasticsearch_enabled_projects).to contain_exactly(project, sub_project, project2)
      end
    end

    context 'when limited indexing is enabled' do
      before do
        stub_ee_application_setting(elasticsearch_limit_indexing: true)
        create(:elasticsearch_indexed_namespace, namespace: group)
      end

      it 'returns all projects under the elastic enabled group' do
        expect(setting.elasticsearch_enabled_projects).to contain_exactly(project, sub_project)
      end
    end
  end

  describe '#elasticsearch_url', feature_category: :global_search do
    using RSpec::Parameterized::TableSyntax

    # rubocop:disable Layout/LineLength -- Keep one-line table syntax in this case
    where(:input_value, :expected_urls) do
      'http://example.com'                                                                | [URI.parse('http://example.com')]
      'http://example.com,https://invalid.invalid:9200'                                   | [URI.parse('http://example.com'), URI.parse('https://invalid.invalid:9200')]
      ' http://example.com, https://invalid.invalid:9200 '                                | [URI.parse('http://example.com'), URI.parse('https://invalid.invalid:9200')]
      'http://example.com/, https://example.com:9200/, https://example.com:9200/prefix//' | [URI.parse('http://example.com'), URI.parse('https://example.com:9200'), URI.parse('https://example.com:9200/prefix')]

      # Array inputs
      ['http://example.com']                                                              | [URI.parse('http://example.com')]
      ['http://example.com', 'https://other.example.com:9200']                            | [URI.parse('http://example.com'), URI.parse('https://other.example.com:9200')]
      ['http://example.com, https://other.example.com:9200']                              | [URI.parse('http://example.com'), URI.parse('https://other.example.com:9200')]
      [' http://example.com ', ' https://other.example.com:9200 ']                        | [URI.parse('http://example.com'), URI.parse('https://other.example.com:9200')]

      # Edge cases
      []                                                                                  | []
      [URI.parse('http://example.com')]                                                   | [URI.parse('http://example.com')]
      ''                                                                                  | []
      nil                                                                                 | []
      123                                                                                 | []
    end
    # rubocop:enable Layout/LineLength

    with_them do
      it 'correctly parses the array input' do
        setting.elasticsearch_url = input_value

        expect(setting.elasticsearch_url).to match_array(expected_urls)
      end
    end
  end

  describe '#elasticsearch_index_settings', feature_category: :global_search do
    subject(:elasticsearch_index_settings) { setting.elasticsearch_index_settings }

    before do
      Elastic::IndexSetting.delete_all
    end

    context 'when no index settings exist' do
      it { is_expected.to be_empty }
    end

    context 'when one index setting exists' do
      let!(:_index_setting) do
        create(:elastic_index_setting, alias_name: 'test-index', number_of_shards: 3, number_of_replicas: 2)
      end

      it 'returns the index setting with correct attributes' do
        expect(elasticsearch_index_settings).to contain_exactly(
          have_attributes(alias_name: 'test-index', number_of_shards: 3, number_of_replicas: 2)
        )
      end
    end

    context 'when multiple index settings exist' do
      let!(:index_alpha) { create(:elastic_index_setting, alias_name: 'index-alpha') }
      let!(:index_beta) { create(:elastic_index_setting, alias_name: 'index-beta') }
      let!(:index_gamma) { create(:elastic_index_setting, alias_name: 'index-gamma') }

      it { is_expected.to eq [index_alpha, index_beta, index_gamma] }
    end
  end

  describe '#elasticsearch_url_with_credentials', feature_category: :global_search do
    let(:elasticsearch_url) { "#{host1},#{host2}" }
    let(:host1) { 'http://example.com' }
    let(:host2) { 'https://example.org:9200' }
    let(:elasticsearch_username) { 'elastic' }
    let(:elasticsearch_password) { 'password' }

    before do
      setting.elasticsearch_url = elasticsearch_url
      setting.elasticsearch_username = elasticsearch_username
      setting.elasticsearch_password = elasticsearch_password
    end

    context 'when credentials are embedded in url' do
      let(:elasticsearch_url) { 'http://username:password@example.com,https://test:test@example.org:9200' }

      it 'ignores them and uses elasticsearch_username and elasticsearch_password settings' do
        expect(setting.elasticsearch_url_with_credentials).to match_array(
          [
            {
              scheme: 'http',
              user: elasticsearch_username,
              password: elasticsearch_password,
              host: 'example.com',
              path: '',
              port: 80
            },
            {
              scheme: 'https',
              user: elasticsearch_username,
              password: elasticsearch_password,
              host: 'example.org',
              path: '',
              port: 9200
            }
          ])
      end
    end

    context 'when credential settings are blank' do
      let(:elasticsearch_username) { nil }
      let(:elasticsearch_password) { nil }

      it 'does not return credential info' do
        expect(setting.elasticsearch_url_with_credentials).to match_array(
          [
            { scheme: 'http', host: 'example.com', path: '', port: 80 },
            { scheme: 'https', host: 'example.org', path: '', port: 9200 }
          ])
      end

      context 'and url contains credentials' do
        let(:elasticsearch_url) { 'http://username:password@example.com,https://test:test@example.org:9200' }

        it 'returns credentials from url' do
          expect(setting.elasticsearch_url_with_credentials).to match_array(
            [
              { scheme: 'http', user: 'username', password: 'password', host: 'example.com', path: '', port: 80 },
              { scheme: 'https', user: 'test', password: 'test', host: 'example.org', path: '', port: 9200 }
            ])
        end
      end

      context 'and url contains credentials with special characters' do
        let(:elasticsearch_url) { 'http://admin:p%40ssword@localhost:9200/' }

        it 'returns decoded credentials from url' do
          expect(setting.elasticsearch_url_with_credentials).to match_array(
            [
              { scheme: 'http', user: 'admin', password: 'p@ssword', host: 'localhost', path: '', port: 9200 }
            ])
        end
      end
    end

    context 'when credentials settings have special characters' do
      let(:elasticsearch_username) { 'foo/admin' }
      let(:elasticsearch_password) { 'b@r+baz!$' }

      it 'returns the correct values' do
        expect(setting.elasticsearch_url_with_credentials).to match_array(
          [
            {
              scheme: 'http',
              user: elasticsearch_username,
              password: elasticsearch_password,
              host: 'example.com',
              path: '',
              port: 80
            },
            {
              scheme: 'https',
              user: elasticsearch_username,
              password: elasticsearch_password,
              host: 'example.org',
              path: '',
              port: 9200
            }
          ])
      end
    end
  end

  describe '#elasticsearch_password', feature_category: :global_search do
    it 'does not modify password if it is unchanged in the form' do
      setting.elasticsearch_password = 'foo'
      setting.elasticsearch_password = ApplicationSetting::MASK_PASSWORD

      expect(setting.elasticsearch_password).to eq('foo')
    end
  end

  describe '#elasticsearch_config', feature_category: :global_search do
    it 'places all elasticsearch configuration values into a hash' do
      allow(Rails.env).to receive(:test?).and_return(false)

      setting.update!(
        elasticsearch_url: 'http://example.com:9200',
        elasticsearch_username: 'foo',
        elasticsearch_password: 'bar',
        elasticsearch_aws: false,
        elasticsearch_aws_region: 'test-region',
        elasticsearch_aws_access_key: 'test-access-key',
        elasticsearch_aws_secret_access_key: 'test-secret-access-key',
        elasticsearch_max_bulk_size_mb: 67,
        elasticsearch_max_bulk_concurrency: 8,
        elasticsearch_client_request_timeout: 30,
        elasticsearch_client_adapter: :net_http
      )

      expect(setting.elasticsearch_config).to eq(
        url: [Search::Elastic::Helper.connection_settings(uri: URI.parse('http://foo:bar@example.com:9200'))],
        aws: false,
        aws_region: 'test-region',
        aws_access_key: 'test-access-key',
        aws_secret_access_key: 'test-secret-access-key',
        client_adapter: 'net_http',
        client_request_timeout: 30,
        max_bulk_size_bytes: 67.megabytes,
        max_bulk_concurrency: 8
      )

      setting.update!(
        elasticsearch_client_request_timeout: 0
      )

      expect(setting.elasticsearch_config)
        .to include(client_request_timeout: described_class::ELASTIC_REQUEST_TIMEOUT)
    end

    context 'when in test environment' do
      it 'uses the ELASTIC_REQUEST_TIMEOUT value instead of the database default' do
        expect(setting.elasticsearch_config)
          .to include(client_request_timeout: described_class::ELASTIC_REQUEST_TIMEOUT)
      end
    end

    context 'when limiting namespaces and projects' do
      before do
        setting.update!(elasticsearch_indexing: true)
        setting.update!(elasticsearch_limit_indexing: true)
      end

      context 'on namespaces' do
        context 'with personal namespaces' do
          let(:namespaces) { create_list(:namespace, 2) }
          let!(:indexed_namespace) { create :elasticsearch_indexed_namespace, namespace: namespaces.last }

          it 'tells you if a namespace is allowed to be indexed' do
            expect(setting.elasticsearch_indexes_namespace?(namespaces.last)).to be_truthy
            expect(setting.elasticsearch_indexes_namespace?(namespaces.first)).to be_falsey
          end
        end

        context 'with groups' do
          let(:groups) { create_list(:group, 2) }
          let!(:indexed_namespace) { create(:elasticsearch_indexed_namespace, namespace: groups.last) }
          let!(:child_group) { create(:group, parent: groups.first) }
          let!(:child_group_indexed_through_parent) { create(:group, parent: groups.last) }

          specify do
            create(:elasticsearch_indexed_namespace, namespace: child_group)

            expect(setting.elasticsearch_limited_namespaces).to match_array(
              [groups.last, child_group, child_group_indexed_through_parent])
            expect(setting.elasticsearch_limited_namespaces(true)).to match_array(
              [groups.last, child_group])
          end
        end

        describe '#elasticsearch_indexes_namespace?' do
          let(:root_group) { create(:group) }
          let(:subgroup) { create(:group, parent: root_group) }

          before do
            create(:elasticsearch_indexed_namespace, namespace: root_group)
          end

          it 'is true for a subgroup indexed through its parent' do
            expect(setting.elasticsearch_indexes_namespace?(subgroup)).to be(true)
          end

          # traversal_ids are still unset while a namespace's own after_create_commit
          # callbacks run, which used to make this false and skip indexing the namespace.
          it 'resolves ancestry from the database when traversal_ids are not populated' do
            subgroup.traversal_ids = []
            ::Search::Elastic::ElasticsearchEnabledCache.delete(:namespace)

            expect(setting.elasticsearch_indexes_namespace?(subgroup)).to be(true)
          end
        end

        describe '#elasticsearch_indexes_project?' do
          shared_examples 'whether the project is indexed' do
            context 'when project is in a subgroup' do
              let(:root_group) { create(:group) }
              let(:subgroup) { create(:group, parent: root_group) }
              let(:project) { create(:project, group: subgroup) }

              before do
                create(:elasticsearch_indexed_namespace, namespace: root_group)
              end

              it 'allows project to be indexed' do
                expect(setting.elasticsearch_indexes_project?(project)).to be(true)
              end
            end

            context 'when project is in a namespace' do
              let(:namespace) { create(:namespace) }
              let(:project) { create(:project, namespace: namespace) }

              before do
                create(:elasticsearch_indexed_namespace, namespace: namespace)
              end

              it 'allows project to be indexed' do
                expect(setting.elasticsearch_indexes_project?(project)).to be(true)
              end
            end
          end

          it_behaves_like 'whether the project is indexed'
        end
      end

      context 'on projects' do
        let_it_be(:projects) { create_list(:project, 2) }
        let_it_be(:indexed_project) { create(:elasticsearch_indexed_project, project: projects.last) }

        it 'tells you if a project is allowed to be indexed' do
          expect(setting.elasticsearch_indexes_project?(projects.last)).to be(true)
          expect(setting.elasticsearch_indexes_project?(projects.first)).to be(false)
        end

        it 'returns projects that are allowed to be indexed' do
          project_indexed_through_namespace = create(:project)
          create :elasticsearch_indexed_namespace, namespace: project_indexed_through_namespace.namespace

          expect(setting.elasticsearch_limited_projects).to match_array(
            [projects.last, project_indexed_through_namespace])
        end

        it 'uses the ElasticsearchEnabledCache cache' do
          expect(::Search::Elastic::ElasticsearchEnabledCache).to receive(:fetch).and_return(true)

          expect(setting.elasticsearch_indexes_project?(projects.first)).to be(true)
        end
      end
    end
  end

  describe '#active_context_indexing_paused?', feature_category: :global_search do
    where(:elasticsearch_pause_indexing, :active_context_pause_indexing, :expected) do
      false | false | false
      true  | false | true
      false | true  | true
      true  | true  | true
    end

    with_them do
      before do
        setting.update!(
          elasticsearch_pause_indexing: elasticsearch_pause_indexing,
          active_context_pause_indexing: active_context_pause_indexing
        )
      end

      it 'returns true if either global or feature-level pause is set' do
        expect(setting.active_context_indexing_paused?).to eq(expected)
      end
    end
  end

  describe '#advanced_search_indexing_paused?', feature_category: :global_search do
    where(:elasticsearch_pause_indexing, :elasticsearch_advanced_search_pause_indexing, :expected) do
      false | false | false
      true  | false | true
      false | true  | true
      true  | true  | true
    end

    with_them do
      before do
        setting.update!(
          elasticsearch_pause_indexing: elasticsearch_pause_indexing,
          elasticsearch_advanced_search_pause_indexing: elasticsearch_advanced_search_pause_indexing
        )
      end

      it 'returns true if either global or feature-level pause is set' do
        expect(setting.advanced_search_indexing_paused?).to eq(expected)
      end
    end
  end

  describe '#invalidate_elasticsearch_indexes_cache', feature_category: :global_search do
    it 'deletes the ElasticsearchEnabledCache for projects and namespaces' do
      expect(::Search::Elastic::ElasticsearchEnabledCache).to receive(:delete).with(:project)
      expect(::Search::Elastic::ElasticsearchEnabledCache).to receive(:delete).with(:namespace)

      setting.invalidate_elasticsearch_indexes_cache!
    end
  end

  describe '#invalidate_elasticsearch_indexes_cache_for_project!', feature_category: :global_search do
    it 'deletes the ElasticsearchEnabledCache for a single project' do
      project_id = 1
      expect(::Search::Elastic::ElasticsearchEnabledCache).to receive(:delete_record).with(:project, project_id)

      setting.invalidate_elasticsearch_indexes_cache_for_project!(project_id)
    end
  end

  describe '#invalidate_elasticsearch_indexes_cache_for_namespace!', feature_category: :global_search do
    it 'deletes the ElasticsearchEnabledCache for a namespace' do
      namespace_id = 1
      expect(::Search::Elastic::ElasticsearchEnabledCache).to receive(:delete_record).with(:namespace, namespace_id)

      setting.invalidate_elasticsearch_indexes_cache_for_namespace!(namespace_id)
    end
  end

  describe '#search_using_elasticsearch?', feature_category: :global_search do
    # Constructs a truth table to run the specs against
    where(
      indexing: [true, false],
      searching: [true, false],
      limiting: [true, false],
      global_search_limited_indexing_enabled:
      [true, false]
    )

    with_them do
      let_it_be(:included_project_container) { create(:elasticsearch_indexed_project) }
      let_it_be(:included_namespace_container) { create(:elasticsearch_indexed_namespace) }

      let_it_be(:included_project) { included_project_container.project }
      let_it_be(:included_namespace) { included_namespace_container.namespace }

      let_it_be(:excluded_project) { create(:project) }
      let_it_be(:excluded_namespace) { create(:namespace) }

      let(:only_when_enabled_globally) { indexing && searching && !limiting }

      subject { setting.search_using_elasticsearch?(scope: scope) }

      before do
        setting.update!(
          elasticsearch_indexing: indexing,
          elasticsearch_search: searching,
          elasticsearch_limit_indexing: limiting
        )

        stub_ee_application_setting(global_search_limited_indexing_enabled: global_search_limited_indexing_enabled)
      end

      context 'for global scope' do
        let(:scope) { nil }

        it { is_expected.to eq(indexing && searching && (!limiting || global_search_limited_indexing_enabled)) }
      end

      context 'for namespace (in scope)' do
        let(:scope) { included_namespace }

        it { is_expected.to eq(indexing && searching) }
      end

      context 'for namespace (not in scope)' do
        let(:scope) { excluded_namespace }

        it { is_expected.to eq(only_when_enabled_globally) }
      end

      context 'for project (in scope)' do
        let(:scope) { included_project }

        it { is_expected.to eq(indexing && searching) }
      end

      context 'for project (not in scope)' do
        let(:scope) { excluded_project }

        it { is_expected.to eq(only_when_enabled_globally) }
      end
    end
  end
end

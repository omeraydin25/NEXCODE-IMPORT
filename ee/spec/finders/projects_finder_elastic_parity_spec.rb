# frozen_string_literal: true

require 'spec_helper'

# Real-index parity: the stubbed examples in
# ee/spec/lib/ee/search/advanced_finders/projects_finder_spec.rb cannot catch a
# divergence between the backends, because they never build a query or index a document.
RSpec.describe ProjectsFinder, :elastic, :sidekiq_inline, feature_category: :global_search do
  let_it_be(:user) { create(:user) }
  let_it_be(:namespace) { create(:group, :public, name: 'GitLab org') }
  let_it_be(:runner_project) { create(:project, :public, namespace: namespace, name: 'GitLab Runner') }
  let_it_be(:docs_project) { create(:project, :public, namespace: namespace, name: 'Runner docs') }
  let_it_be(:unrelated) { create(:project, :public, name: 'something else') }
  # Neither its name nor its namespace contains "lab"; only the description does.
  let_it_be(:description_only) do
    create(:project, :public, name: 'Docs site', description: 'collaboration tooling')
  end

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
    # let_it_be records are created before indexing is enabled, so nothing tracked them.
    ::Elastic::ProcessInitialBookkeepingService.track!(runner_project, docs_project, unrelated,
      description_only)
    ensure_elasticsearch_index!
  end

  def results_for(term, flag:, as: user)
    stub_feature_flags(projects_advanced_finder: flag)
    described_class.new(params: { search: term }, current_user: as).execute.to_a
  end

  # The finder falls back to PostgreSQL when Elasticsearch has no hits, so a parity check
  # alone would also pass with nothing indexed. Each example asserts the hits directly.
  def elasticsearch_ids(term)
    ::Search::AdvancedFinders::ProjectsFinder.new(user, { search: term }).execute
  end

  # PostgreSQL's fuzzy_search matches substrings, and on the projects index only
  # name_with_namespace is ngram-analysed.
  it 'matches a substring of a project name, as PostgreSQL does' do
    expect(elasticsearch_ids('lab')).to include(runner_project.id)
    expect(results_for('lab', flag: true)).to include(runner_project)
  end

  it 'returns the same projects with the flag on and off' do
    expect(elasticsearch_ids('Runner')).to include(runner_project.id, docs_project.id)

    with_flag_on = results_for('Runner', flag: true)
    with_flag_off = results_for('Runner', flag: false)

    expect(with_flag_on).to match_array(with_flag_off)
    expect(with_flag_on).to include(runner_project, docs_project)
  end

  it 'does not leak a project the user cannot read' do
    private_project = create(:project, :private, namespace: namespace, name: 'GitLab Secret')
    ::Elastic::ProcessInitialBookkeepingService.track!(private_project)
    ensure_elasticsearch_index!

    expect(elasticsearch_ids('GitLab')).to include(runner_project.id).and exclude(private_project.id)
    expect(results_for('GitLab', flag: true)).not_to include(private_project)
  end

  # name_with_namespace carries the namespace, so Elasticsearch also hits projects whose
  # namespace matched. by_search re-applies the term, keeping the result a subset.
  it 'does not return projects matched only through their namespace' do
    expect(elasticsearch_ids('org')).to include(runner_project.id)
    expect(results_for('org', flag: true)).to match_array(results_for('org', flag: false))
  end

  # Leaks are impossible now that PostgreSQL applies visibility, but missing results are
  # not: Elasticsearch runs its own visibility filter before ProjectsFinder intersects.
  # If it drops something PostgreSQL would show, the backends disagree silently.
  describe 'visibility parity across actors' do
    let_it_be(:member) { create(:user) }
    let_it_be(:external) { create(:user, external: true) }
    let_it_be(:admin) { create(:admin) }
    let_it_be(:member_private) do
      create(:project, :private, namespace: namespace, name: 'GitLab Private', developers: member)
    end

    # Without an internal project the external and regular sets are identical, so the
    # external example would pass even if external visibility were broken.
    let_it_be(:internal_project) do
      create(:project, :internal, namespace: namespace, name: 'GitLab Internal')
    end

    before do
      ::Elastic::ProcessInitialBookkeepingService.track!(member_private, internal_project)
      ensure_elasticsearch_index!
    end

    it 'returns the same projects to a member of a private project' do
      expect(results_for('GitLab', flag: true, as: member))
        .to match_array(results_for('GitLab', flag: false, as: member))
        .and include(member_private)
    end

    it 'returns the same projects to an external user, who cannot see the internal one' do
      expect(results_for('GitLab', flag: true, as: external))
        .to match_array(results_for('GitLab', flag: false, as: external))
        .and exclude(internal_project)
    end

    it 'returns the internal project to a regular user' do
      expect(results_for('GitLab', flag: true, as: member))
        .to match_array(results_for('GitLab', flag: false, as: member))
        .and include(internal_project)
    end

    it 'returns the same projects to an anonymous user' do
      expect(results_for('GitLab', flag: true, as: nil))
        .to match_array(results_for('GitLab', flag: false, as: nil))
    end

    it 'returns the same projects to an admin in admin mode', :enable_admin_mode do
      expect(results_for('GitLab', flag: true, as: admin))
        .to match_array(results_for('GitLab', flag: false, as: admin))
    end
  end

  # Known difference, tracked in https://gitlab.com/gitlab-org/gitlab/-/issues/640027.
  # Remove `pending` once `description` carries my_ngram_analyzer: ngram-analysing
  # name and path alone does not make a description-only match pass.
  it 'matches a substring of a description, as PostgreSQL does' do
    # PostgreSQL finds it through the description; Elasticsearch has no ngram field for it.
    expect(results_for('lab', flag: false)).to include(description_only)

    pending 'description is not ngram-analysed on the projects index'
    expect(elasticsearch_ids('lab')).to include(description_only.id)
  end
end

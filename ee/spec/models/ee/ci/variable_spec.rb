# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Variable, feature_category: :secrets_management do
  describe '.migratable_to_secrets' do
    let_it_be(:project) { create(:project) }
    let_it_be(:all_environments) { create(:ci_variable, project: project, key: 'ALL', environment_scope: '*') }
    let_it_be(:production) { create(:ci_variable, project: project, key: 'PROD', environment_scope: 'production') }

    before_all do
      create(:ci_variable, project: project, key: 'REVIEW', environment_scope: 'review/*')
      create(:ci_variable, project: project, key: 'TAKEN')
    end

    it 'keeps variables whose key no secret has and whose environment scope is `*` or one environment' do
      expect(project.variables.migratable_to_secrets(%w[TAKEN])).to contain_exactly(all_environments, production)
    end
  end
end

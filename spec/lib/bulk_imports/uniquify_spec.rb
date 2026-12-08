# frozen_string_literal: true

require 'spec_helper'

RSpec.describe BulkImports::Uniquify, feature_category: :importers do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:parent) { create(:group) }
  let_it_be(:existing) { create(:group, parent: parent, name: 'My Group', path: 'my-group') }
  let_it_be(:existing_suffixed) { create(:group, parent: parent, path: 'my-group_1') }

  let(:uniquifier) { Class.new { include BulkImports::Uniquify }.new }

  subject(:uniquify) { uniquifier.send(:uniquify, parent, value, data_type) }

  where(:data_type, :value, :expected) do
    :path | 'my-group' | 'my-group_2'
    :path | 'My-Group' | 'My-Group_2'
    :path | 'Other'    | 'Other'
    :name | 'My Group' | 'My Group_1'
    :name | 'my group' | 'my group'
  end

  with_them do
    it { is_expected.to eq(expected) }
  end
end

# frozen_string_literal: true

module Workforce
  class HierarchyPolicy < ::BasePolicy
    delegate { @subject.group }
  end
end

# frozen_string_literal: true

module QA
  module EE
    module Page
      module Project
        module Secure
          class Show < QA::Page::Base
            include Page::Component::SecureReport

            view 'ee/app/assets/javascripts/vulnerability_report/components/vulnerability_list.vue' do
              element 'false-positive-vulnerability'
            end

            def has_false_positive_vulnerability?
              has_element?('false-positive-vulnerability')
            end
          end
        end
      end
    end
  end
end

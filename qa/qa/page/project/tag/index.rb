# frozen_string_literal: true

module QA
  module Page
    module Project
      module Tag
        class Index < Page::Base
          view 'app/views/projects/tags/index.html.haml' do
            element 'new-tag-button'
          end

          def click_new_tag_button
            click_element('new-tag-button')
          end

          def wait_for_new_tag_button
            wait_until(sleep_interval: 1, message: 'Wait for the New tag button') do
              has_element?('new-tag-button', wait: 1)
            end
          end
        end
      end
    end
  end
end

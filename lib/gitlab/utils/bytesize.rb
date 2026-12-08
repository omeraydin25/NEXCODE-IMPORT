# frozen_string_literal: true

module Gitlab
  module Utils
    module Bytesize
      module_function

      def too_long_message(size, max_size)
        return if size <= max_size

        format(_('is too long (%{size}). The maximum size is %{max_size}.'), {
          size: ActiveSupport::NumberHelper.number_to_human_size(size),
          max_size: ActiveSupport::NumberHelper.number_to_human_size(max_size)
        })
      end
    end
  end
end

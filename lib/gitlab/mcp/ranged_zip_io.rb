# frozen_string_literal: true

module Gitlab
  module Mcp
    # Adapts Gitlab::HttpIO for Zip::File.open_buffer, so a zip's central directory
    # and a single entry are fetched through ranged requests instead of downloading
    # the whole archive.
    class RangedZipIo < SimpleDelegator
      # @note rubyzip calls eof, but HttpIO only defines eof?.
      def eof
        __getobj__.eof?
      end

      # @note Zip::File reopens entry streams from io.path, so HttpIO#path must stay hidden.
      def respond_to?(name, include_private = false)
        return false if name == :path

        super
      end

      # @note rubyzip rescues only the Errno::EINVAL a File raises for an out-of-range seek.
      def seek(amount, whence = IO::SEEK_SET)
        __getobj__.seek(amount, whence)
      rescue RuntimeError => e
        raise Errno::EINVAL, e.message
      end
    end
  end
end

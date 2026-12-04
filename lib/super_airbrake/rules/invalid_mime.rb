# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # 無效的 MIME type，通常來自信件掃描機器人或惡意請求，不通報
    class InvalidMime < Rule
      rule_name :invalid_mime
      enabled_by_default true
      defaults exceptions: ["ActionDispatch::Http::MimeNegotiation::InvalidType", "Mime::Type::InvalidMimeType"]

      def call(notice)
        exception = notice.stash[:exception]
        return unless exception

        notice.ignore! if Array(options[:exceptions]).any? { |name| Matcher.kind_of_name?(exception, name) }
      end
    end
  end
end

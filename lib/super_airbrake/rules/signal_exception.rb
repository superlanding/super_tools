# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # Puma worker 重啟、Kamal rolling deploy 對舊容器發 SIGTERM，屬正常行為，不通報
    class SignalException < Rule
      rule_name :signal_exception
      enabled_by_default true
      defaults exceptions: ["SignalException"]

      def call(notice)
        exception = notice.stash[:exception]
        return unless exception

        notice.ignore! if Array(options[:exceptions]).any? { |name| Matcher.kind_of_name?(exception, name) }
      end
    end
  end
end

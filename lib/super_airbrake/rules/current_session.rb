# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # 通報附上登入者資訊，內容由專案的 lambda 決定；lambda 出錯時不附、照常通報
    class CurrentSession < Rule
      rule_name :current_session
      enabled_by_default false
      defaults key: :current_session
      required_options :with

      def call(notice)
        notice[:context][options[:key]] = options[:with].call
      rescue StandardError
        nil
      end
    end
  end
end

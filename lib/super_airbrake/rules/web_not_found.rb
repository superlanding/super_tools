# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # 網頁請求裡 Rails 回 404 的例外不通報（使用者已經看到 404 頁）。
    # status 依 ActionDispatch 的 rescue_responses 判斷，專案自己加的對應（例如 MissingController → :not_found）也算。
    # web_only: true 時只看有 rack_request 的 notice，job 裡的 RecordNotFound 照報。
    # except:   ->(notice) { ... } 回 true 的照報。
    class WebNotFound < Rule
      rule_name :web_not_found
      enabled_by_default false
      defaults statuses: [404], web_only: true, except: nil

      def call(notice)
        return if options[:web_only] && Matcher.rack_request(notice).nil?
        return unless Array(options[:statuses]).include?(Matcher.status_for(notice.stash[:exception]))
        return if options[:except] && options[:except].call(notice)

        notice.ignore!
      end
    end
  end
end

# frozen_string_literal: true

require "active_support/number_helper"

module SuperAirbrake
  module Rules
    # request 跑贏反向代理（kamal-proxy）response_timeout：使用者已看到 504，Rails 仍默默做完。
    # 在效能事件裡偵測，另發一筆 error_class 的錯誤通報。
    # 只看 PerformanceBreakdown（帶 db／view 耗時）；沒碰 DB 也沒 render 的 request 不會產生它。
    # 需要 performance_stats 開著才會跑。
    class ProxyTimeout < Rule
      VIA = [:performance_filter].freeze

      rule_name :proxy_timeout
      kind :performance
      enabled_by_default false
      defaults via: :performance_filter
      required_options :threshold_ms, :error_class

      def build(installer)
        @notifier = installer.notifier
        self
      end

      def call(metric)
        return unless metric.is_a?(::Airbrake::PerformanceBreakdown) && metric.timing >= options[:threshold_ms]

        notify(metric)
      end

      private

      def validate!
        super
        raise ArgumentError, "proxy_timeout 的 via 只能是 #{VIA.inspect}" unless VIA.include?(options[:via])
      end

      def notify(metric)
        exception = options[:error_class].new(
          "用時 #{ActiveSupport::NumberHelper.number_to_delimited(metric.timing.round)}ms " \
          "(超過 kamal proxy timeout #{options[:threshold_ms] / 1000}s)"
        )
        @notifier.notify(exception) do |notice|
          notice[:context][:httpMethod]   = metric.method
          notice[:context][:route]        = metric.route
          # GitHub issue 本文只顯示 URL 欄，不顯示 route
          notice[:context][:url]          = url_for(metric)
          notice[:context][:responseType] = metric.response_type
          notice[:params][:timing_ms]     = metric.timing.round
          # db + view 通常湊不滿 timing_ms，差額是等外部服務與 Ruby 自身運算
          notice[:params][:db_ms]         = metric.groups[:db] && metric.groups[:db].round
          notice[:params][:view_ms]       = metric.groups[:view] && metric.groups[:view].round
          notice[:params][:request_time]  = metric.time
        end
      end

      # 多網域的 route 樣板會相同，補上網域才分得開
      def url_for(metric)
        request = metric.stash[:request]
        request ? "#{request.base_url}#{metric.route}" : metric.route
      end
    end
  end
end

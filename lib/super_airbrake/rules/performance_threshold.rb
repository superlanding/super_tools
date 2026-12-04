# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # 效能事件：低於門檻（c.performance_threshold_ms，或規則參數 threshold_ms）不上報
    class PerformanceThreshold < Rule
      rule_name :performance_threshold
      kind :performance
      enabled_by_default true
      defaults threshold_ms: nil

      def threshold_ms
        options[:threshold_ms] || (config && config.performance_threshold_ms)
      end

      def call(metric)
        threshold = threshold_ms
        metric.ignore! if threshold && metric.timing < threshold
      end
    end
  end
end

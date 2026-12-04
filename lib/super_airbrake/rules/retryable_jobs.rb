# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # Sidekiq 原生 retry（sidekiq_options retry: N）重試期間的失敗不通報，次數用完才通報。
    # 只影響 Sidekiq middleware 那筆 notice（params[:job]）；沒載入 Sidekiq 的專案不會掛。
    class RetryableJobs < Rule
      rule_name :retryable_jobs
      enabled_by_default true
      defaults max_retries: nil

      def self.available?
        defined?(::Airbrake::Sidekiq::RetryableJobsFilter) ? true : false
      end

      def build(_installer)
        return nil unless self.class.available?

        ::Airbrake::Sidekiq::RetryableJobsFilter.new(max_retries: options[:max_retries])
      end
    end
  end
end

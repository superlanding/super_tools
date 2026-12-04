# frozen_string_literal: true

module SuperAirbrake
  # c.query_stats = :skip_fast
  # 低於效能門檻的 SQL 不跑 Airbrake 的 Kernel.caller（那是每句 SQL 都要付的成本），門檻以上照舊上報。
  # 門檻與 performance_threshold 相同，否則慢查詢會漏報。
  module SkipFastQuery
    class << self
      attr_accessor :threshold_ms

      def install!(threshold_ms)
        require "airbrake/rails/active_record_subscriber"

        self.threshold_ms = threshold_ms
        subscriber = ::Airbrake::Rails::ActiveRecordSubscriber
        subscriber.prepend(self) unless subscriber.ancestors.include?(self)
        silence_backtrace!
      end

      private

      # 慢查詢的呼叫位置不能指到這支檔案
      def silence_backtrace!
        return if (defined?(@silenced) && @silenced) || !defined?(::Rails) || !::Rails.respond_to?(:backtrace_cleaner)

        file = __FILE__
        ::Rails.backtrace_cleaner.add_silencer { |line| line.include?(file) }
        @silenced = true
      end
    end

    def call(*args)
      threshold = SuperAirbrake::SkipFastQuery.threshold_ms
      return if threshold && ActiveSupport::Notifications::Event.new(*args).duration < threshold

      super
    end
  end
end

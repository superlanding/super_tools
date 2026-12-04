# frozen_string_literal: true

require "super_airbrake"

module SuperAirbrake
  # 測試用：不碰全域 Airbrake，用 airbrake-ruby 真的 FilterChain 跑規則（含 weight 排序）。
  #
  #   require "super_airbrake/testing"
  #   notifier = SuperAirbrake::Testing.install { |c| c.rule :web_not_found }
  #   notice = notifier.build_notice(ActiveRecord::RecordNotFound.new, rack_request: request)
  #   assert notifier.refine(notice).ignored?
  module Testing
    class Notifier
      attr_reader :notified, :config, :configure_calls, :filters, :performance_filters
      attr_accessor :super_airbrake_config

      def initialize
        @notice_chain = ::Airbrake::FilterChain.new
        @performance_chain = ::Airbrake::FilterChain.new
        @filters = []
        @performance_filters = []
        @notified = []
        @config = ::Airbrake::Config.new
        @configure_calls = 0
      end

      def configure
        @configure_calls += 1
        yield @config
      end

      def configured?
        @configure_calls > 0
      end

      def add_filter(filter = nil, &block)
        filter ||= block
        @filters << filter
        @notice_chain.add_filter(filter)
      end

      def add_performance_filter(filter = nil, &block)
        filter ||= block
        @performance_filters << filter
        @performance_chain.add_filter(filter)
      end

      def filter_names
        @filters.map { |filter| filter.respond_to?(:name) ? filter.name : filter.class.name }
      end

      def performance_filter_names
        @performance_filters.map { |filter| filter.respond_to?(:name) ? filter.name : filter.class.name }
      end

      def notify(exception, params = {})
        notice = ::Airbrake::Notice.new(exception, params)
        yield notice if block_given?
        refine(notice)
        @notified << notice unless notice.ignored?
        notice
      end

      def refine(notice)
        @notice_chain.refine(notice)
        notice
      end

      def refine_metric(metric)
        @performance_chain.refine(metric)
        metric
      end

      # rack_request 可以直接給 request；或給 controller 由這裡組一個帶 action_controller.instance 的 request
      def build_notice(exception, rack_request: nil, controller: nil, params: nil)
        notice = ::Airbrake::Notice.new(exception)
        if controller
          require "rack/mock"
          env = ::Rack::MockRequest.env_for("/")
          env["action_controller.instance"] = controller
          rack_request ||= ::Rack::Request.new(env)
        end
        notice.stash[:rack_request] = rack_request if rack_request
        notice[:params] = params if params
        notice
      end
    end

    # 建一個獨立的 Configuration 並裝到測試用 Notifier，不影響 SuperAirbrake.configure 的全域狀態
    def self.install(notifier = Notifier.new)
      config = Configuration.new
      yield config if block_given?
      Installer.new(config, notifier: notifier, airbrake_config: notifier.config).install
      notifier.super_airbrake_config = config
      notifier
    end
  end
end

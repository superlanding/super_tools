# frozen_string_literal: true

# SuperAirbrake 的測試只載入 Rails 的 railties／actionpack、sidekiq 與 airbrake，不載入 super_tools 其他工具，
# 所以也能在一頁商店的舊組合（Ruby 2.6.7／Rails 5.2.8／airbrake 13.0.1）下跑：
#   BUNDLE_GEMFILE=gemfiles/super_airbrake_legacy.gemfile bundle exec rake super_airbrake
ENV["RAILS_ENV"] ||= "test"
$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

# concurrent-ruby >= 1.3.5 不再載入 logger，Rails 6.1 以前要先 require（同 test/test_helper.rb）
require "logger"
require "minitest/autorun"
require "minitest/mock"
require "rails"
require "action_controller"
require "action_dispatch"
require "sidekiq"
require "super_airbrake"
require "super_airbrake/testing"

module SuperAirbrakeTestApp
  # 用名字假扮各版本 Rails 才有的例外，matcher 比對的是名稱，不需要真的類別
  def self.named_exception(name, parent = StandardError)
    Class.new(parent) do
      define_singleton_method(:name) { name }
      define_singleton_method(:to_s) { name }
    end
  end

  RecordNotFound = named_exception("ActiveRecord::RecordNotFound")
  MissingController = named_exception("ActionDispatch::MissingController")
  InvalidMimeType = named_exception("Mime::Type::InvalidMimeType")
  InvalidType = named_exception("ActionDispatch::Http::MimeNegotiation::InvalidType", InvalidMimeType)
  # Rails 5.2 的 InvalidAuthenticityToken 不是 autoload 常數，用名稱假扮（rescue_responses 內建對應 422）
  InvalidAuthenticityToken = named_exception("ActionController::InvalidAuthenticityToken")
  class ProxyTimeoutError < StandardError; end

  # 真實的 app 由 ActiveRecord railtie／專案的 config.action_dispatch.rescue_responses 加上這些對應
  ActionDispatch::ExceptionWrapper.rescue_responses.merge!(
    "ActiveRecord::RecordNotFound" => :not_found,
    "ActionDispatch::MissingController" => :not_found
  )

  class FrontController < ActionController::Metal; end
end

module Admin
  class BaseController < ActionController::Metal; end
  class OrdersController < BaseController; end
  module Payment
    class BillingsController < ActionController::Metal; end
  end
end

module System
  class OrdersController < Admin::BaseController; end
end

module Api
  class OrdersController < ActionController::Metal; end
end

module SuperAirbrakeTestHelpers
  def install(&block)
    SuperAirbrake::Testing.install(&block)
  end

  def web_request(host: "www.example.com", path: "/")
    ActionDispatch::TestRequest.create("HTTP_HOST" => host, "PATH_INFO" => path)
  end

  def notice_for(notifier, exception, **options)
    notifier.build_notice(exception, **options)
  end

  def ignored?(notifier, exception, **options)
    notifier.refine(notifier.build_notice(exception, **options)).ignored?
  end

  def breakdown(timing, host: nil)
    metric = Airbrake::PerformanceBreakdown.new(
      method: "GET", route: "/orders(.:format)", response_type: :html,
      groups: { db: 12.4, view: 30.6 }, timing: timing, time: Time.utc(2026, 11, 19, 14, 0)
    )
    metric.stash[:request] = ActionDispatch::TestRequest.create("HTTP_HOST" => host) if host
    metric
  end

  def with_env(key, value)
    original = ENV.key?(key) ? ENV[key] : :__absent__
    value.nil? ? ENV.delete(key) : ENV[key] = value
    yield
  ensure
    original == :__absent__ ? ENV.delete(key) : ENV[key] = original
  end
end

# frozen_string_literal: true

# SuperAirbrake：把 Airbrake 的共用通報規則收在同一個地方，各專案只寫自己的差異。
# 不會被 `require "super_tools"` 自動載入，使用的專案要自己 `require "super_airbrake"`。
# 本目錄的程式維持 Ruby 2.6／ActiveSupport 5.2／airbrake 13.0.1 相容（一頁商店仍在這個組合）。
begin
  require "airbrake"
rescue LoadError
  raise LoadError, "SuperAirbrake 需要 gem 'airbrake'，請在 Gemfile 加入 gem \"airbrake\""
end

require "logger"
require "active_support"
require "active_support/core_ext/object/blank"

module SuperAirbrake
  class Error < StandardError; end
  # 同一個 process 只能 configure 一次，避免同一批 filter 重複掛兩次
  class AlreadyConfigured < Error; end
  # configure 結束後設定就凍結
  class ConfigurationFrozen < Error; end
  class UnknownRule < Error; end
end

require "super_airbrake/rule"
require "super_airbrake/matcher"
require "super_airbrake/safe_filter"
require "super_airbrake/skip_fast_query"
require "super_airbrake/rules/blocklist"
require "super_airbrake/rules/referer_blocklist"
require "super_airbrake/rules/signal_exception"
require "super_airbrake/rules/invalid_mime"
require "super_airbrake/rules/retryable_jobs"
require "super_airbrake/rules/web_not_found"
require "super_airbrake/rules/current_session"
require "super_airbrake/rules/performance_threshold"
require "super_airbrake/rules/proxy_timeout"
require "super_airbrake/rules/ignore"
require "super_airbrake/configuration"
require "super_airbrake/installer"

module SuperAirbrake
  # 內建規則，順序就是 explain 與掛載的順序
  BUILTIN_RULES = [
    Rules::Blocklist,
    Rules::RefererBlocklist,
    Rules::SignalException,
    Rules::InvalidMime,
    Rules::RetryableJobs,
    Rules::WebNotFound,
    Rules::CurrentSession,
    Rules::PerformanceThreshold,
    Rules::ProxyTimeout
  ].freeze

  class << self
    # 專案的 config/initializers/airbrake.rb 呼叫一次。
    # notifier／airbrake_config 只在測試時替換（見 SuperAirbrake::Testing）。
    def configure(notifier: ::Airbrake, airbrake_config: nil)
      raise AlreadyConfigured, "SuperAirbrake.configure 已經執行過，同一個 process 只能呼叫一次" if @config

      config = Configuration.new
      yield config if block_given?
      Installer.new(config, notifier: notifier, airbrake_config: airbrake_config || ::Airbrake::Config.instance).install
      @config = config
    end

    def config
      @config
    end

    def configured?
      !@config.nil?
    end

    # [{ name:, kind:, enabled:, source:, options: }, ...]
    def rules
      @config ? @config.rules_summary : []
    end

    def explain
      @config ? @config.explain : "SuperAirbrake 尚未設定"
    end

    # 只給測試用：清掉設定，讓下一個測試能再 configure。已經掛到 Airbrake 的 filter 不會拿掉。
    def reset!
      @config = nil
      SkipFastQuery.threshold_ms = nil
    end

    # 註冊專案自訂的規則類別，之後就能用 c.rule :name 開啟
    def register(rule_class)
      Rule.register(rule_class)
    end
  end

  BUILTIN_RULES.each { |rule_class| register(rule_class) }
end

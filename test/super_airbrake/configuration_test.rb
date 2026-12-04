# frozen_string_literal: true

require "super_airbrake_helper"

class SuperAirbrakeConfigurationTest < Minitest::Test
  include SuperAirbrakeTestHelpers

  def test_內建規則與預設開關
    config = SuperAirbrake::Configuration.new
    states = config.rules_summary.map { |rule| [rule[:name], rule[:enabled]] }

    assert_equal [
      [:blocklist, true], [:referer_blocklist, true], [:signal_exception, true], [:invalid_mime, true],
      [:retryable_jobs, true], [:web_not_found, false], [:current_session, false],
      [:performance_threshold, true], [:proxy_timeout, false]
    ], states
  end

  def test_設定預設值
    config = SuperAirbrake::Configuration.new

    with_env("APP_REVISION", "abc123") do
      assert_equal "abc123", config.app_version
    end
    assert_equal %w[development test], config.ignore_environments
    assert_equal 1500, config.performance_threshold_ms
    assert_equal true, config.sync_revision_env
    assert_nil config.timeout
    assert_nil config.performance_stats
    assert_nil config.query_stats
    assert_equal "test", config.environment
  end

  def test_明確設成_nil_與沒設不同
    config = SuperAirbrake::Configuration.new
    config.app_version = nil

    with_env("APP_REVISION", "abc123") do
      assert_nil config.app_version
      assert config.set?(:app_version)
    end
  end

  def test_query_stats_與門檻的輸入檢查
    config = SuperAirbrake::Configuration.new

    assert_raises(ArgumentError) { config.query_stats = :fast }
    assert_raises(ArgumentError) { config.performance_threshold_ms = "1500" }
  end

  def test_rule_enable_disable
    config = SuperAirbrake::Configuration.new
    config.rule :web_not_found, statuses: [410]
    config.disable :signal_exception

    assert config.entry(:web_not_found).enabled
    assert_equal({ statuses: [410] }, config.entry(:web_not_found).options)
    refute config.entry(:signal_exception).enabled

    config.enable :signal_exception
    assert config.entry(:signal_exception).enabled
  end

  def test_rule_參數可以分次覆寫
    config = SuperAirbrake::Configuration.new
    config.rule :web_not_found, statuses: [410]
    config.rule :web_not_found, web_only: false

    assert_equal({ statuses: [410], web_only: false }, config.entry(:web_not_found).options)
  end

  def test_不認得的規則名稱
    config = SuperAirbrake::Configuration.new

    assert_raises(SuperAirbrake::UnknownRule) { config.rule :nope }
    assert_raises(SuperAirbrake::UnknownRule) { config.disable :nope }
    assert_raises(SuperAirbrake::UnknownRule) { config.replace(:nope) { |_| nil } }
  end

  def test_replace_可給_block_物件或_rule_類別
    custom = Class.new(SuperAirbrake::Rule) do
      rule_name :custom_signal
      def call(notice)
        notice.ignore! if notice.stash[:exception].message == "SIGTERM"
      end
    end
    notifier = install { |c| c.replace :signal_exception, custom }
    assert ignored?(notifier, SignalException.new("TERM"))

    by_block = install { |c| c.replace(:signal_exception) { |notice| notice.ignore! if notice.stash[:exception].is_a?(KeyError) } }
    assert ignored?(by_block, KeyError.new)
    refute ignored?(by_block, SignalException.new("TERM"))

    entry = by_block.super_airbrake_config.entry(:signal_exception)
    assert_equal :replaced, entry.source
  end

  def test_replace_要給_callable_或_block_擇一
    config = SuperAirbrake::Configuration.new

    assert_raises(ArgumentError) { config.replace(:signal_exception) }
    assert_raises(ArgumentError) { config.replace(:signal_exception, ->(_) {}) { |_| nil } }
  end

  def test_自訂規則名稱不能重複
    config = SuperAirbrake::Configuration.new
    config.filter(:mine) { |_| nil }

    assert_raises(ArgumentError) { config.filter(:mine) { |_| nil } }
    assert_raises(ArgumentError) { config.ignore RuntimeError, name: :blocklist }
  end

  def test_filter_與_after_install_要給_block
    config = SuperAirbrake::Configuration.new

    assert_raises(ArgumentError) { config.filter(:x) }
    assert_raises(ArgumentError) { config.performance_filter(:x) }
    assert_raises(ArgumentError) { config.after_install }
    assert_raises(ArgumentError) { config.airbrake }
  end

  def test_explain_列出每條規則與設定
    notifier = install do |c|
      c.performance_threshold_ms = 4000
      c.rule :web_not_found
      c.disable :invalid_mime
      c.ignore "ActiveRecord::RecordNotFound", name: :admin_not_found, controller: "Admin::BaseController", controller_path: %r{\Aadmin/}
    end
    text = notifier.super_airbrake_config.explain

    assert_match(/\[開\] web_not_found/, text)
    assert_match(/\[關\] invalid_mime/, text)
    assert_match(/\[開\] admin_not_found +notice +custom/, text)
    assert_includes text, 'matcher=ActiveRecord::RecordNotFound controller="Admin::BaseController" controller_path=/\\Aadmin\\//'

    assert_match(/performance_threshold_ms=4000/, text)
  end
end

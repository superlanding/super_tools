# frozen_string_literal: true

require "super_airbrake_helper"

# SuperAirbrake.configure（全域入口）；用測試 Notifier 取代真的 Airbrake
class SuperAirbrakeGlobalTest < Minitest::Test
  def setup
    SuperAirbrake.reset!
    @notifier = SuperAirbrake::Testing::Notifier.new
  end

  def teardown
    SuperAirbrake.reset!
  end

  def configure(&block)
    SuperAirbrake.configure(notifier: @notifier, airbrake_config: @notifier.config, &block)
  end

  def test_configure_回傳設定並記住
    config = configure { |c| c.rule :web_not_found }

    assert SuperAirbrake.configured?
    assert_same config, SuperAirbrake.config
    assert_includes @notifier.filter_names, :web_not_found
  end

  def test_configure_呼叫兩次會報錯
    configure

    error = assert_raises(SuperAirbrake::AlreadyConfigured) { configure }
    assert_match(/只能呼叫一次/, error.message)
  end

  def test_設定區塊出錯時不算設定完成
    assert_raises(ArgumentError) { configure { |c| c.rule :current_session } }
    refute SuperAirbrake.configured?

    configure
    assert SuperAirbrake.configured?
  end

  def test_rules_與_explain
    assert_equal [], SuperAirbrake.rules
    assert_equal "SuperAirbrake 尚未設定", SuperAirbrake.explain

    configure { |c| c.disable :invalid_mime }

    assert_equal false, SuperAirbrake.rules.find { |r| r[:name] == :invalid_mime }[:enabled]
    assert_match(/\[關\] invalid_mime/, SuperAirbrake.explain)
  end

  def test_預設_notifier_是_airbrake
    assert_equal({ notifier: ::Airbrake, airbrake_config: nil }.keys, SuperAirbrake.method(:configure).parameters.map(&:last))
  end
end

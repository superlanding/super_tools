# frozen_string_literal: true

require "super_airbrake_helper"

class SuperAirbrakeInstallerTest < Minitest::Test
  include SuperAirbrakeTestHelpers

  def teardown
    SuperAirbrake::SkipFastQuery.threshold_ms = nil
  end

  def test_沒有憑證_不呼叫_airbrake_configure_但規則照掛
    notifier = install { |c| c.project_id = ""; c.project_key = "k" }

    refute notifier.configured?
    assert_includes notifier.filter_names, :blocklist
    assert ignored?(notifier, SignalException.new("TERM"))
  end

  def test_有憑證_設定_airbrake
    logger = Logger.new(nil)
    notifier = install do |c|
      c.project_id = 1
      c.project_key = "key"
      c.environment = "production"
      c.ignore_environments = %i[development test staging]
      c.root_directory = "/app"
      c.logger = logger
      c.timeout = 10
      c.app_version = "rev1"
      c.performance_stats = false
      c.sync_revision_env = false
    end
    config = notifier.config

    assert notifier.configured?
    assert_equal 1, config.project_id
    assert_equal "key", config.project_key
    assert_equal "production", config.environment
    assert_equal %i[development test staging], config.ignore_environments
    assert_equal "/app", config.root_directory
    assert_same logger, config.logger
    assert_equal 10, config.timeout
    assert_equal "rev1", config.app_version
    assert_equal false, config.performance_stats
  end

  def test_設成_nil_的項目不碰_airbrake_預設
    before = Airbrake::Config.new
    notifier = install do |c|
      c.project_id = 1
      c.project_key = "key"
      c.logger = Logger.new(nil)
      c.timeout = nil
      c.performance_stats = nil
      c.app_version = nil
      c.root_directory = nil
    end

    assert_same_value before.timeout, notifier.config.timeout
    assert_same_value before.performance_stats, notifier.config.performance_stats
    assert_nil notifier.config.app_version
  end

  def assert_same_value(expected, actual)
    expected.nil? ? assert_nil(actual) : assert_equal(expected, actual)
  end

  def test_airbrake_逃生門
    notifier = install do |c|
      c.project_id = 1
      c.project_key = "key"
      c.logger = Logger.new(nil)
      c.airbrake { |a| a.code_hunks = false }
    end

    assert_equal false, notifier.config.code_hunks
  end

  def test_revision_同步給_airbrake_deploy
    with_env("REVISION", nil) do
      install { |c| c.project_id = 1; c.project_key = "k"; c.logger = Logger.new(nil); c.app_version = "rev9" }
      assert_equal "rev9", ENV["REVISION"]
    end

    with_env("REVISION", "keep") do
      install { |c| c.project_id = 1; c.project_key = "k"; c.logger = Logger.new(nil); c.app_version = "rev9" }
      assert_equal "keep", ENV["REVISION"]
    end

    with_env("REVISION", nil) do
      install { |c| c.project_id = 1; c.project_key = "k"; c.logger = Logger.new(nil); c.app_version = "rev9"; c.sync_revision_env = false }
      assert_nil ENV["REVISION"]
    end
  end

  def test_query_stats_true_false_不論有沒有憑證都套用
    notifier = install { |c| c.query_stats = false }
    assert_equal false, notifier.config.query_stats

    notifier = install { |c| c.query_stats = true }
    assert_equal true, notifier.config.query_stats
  end

  def test_query_stats_skip_fast_用效能門檻
    install do |c|
      c.performance_threshold_ms = 2000
      c.query_stats = :skip_fast
    end

    assert_equal 2000, SuperAirbrake::SkipFastQuery.threshold_ms
    assert_includes Airbrake::Rails::ActiveRecordSubscriber.ancestors, SuperAirbrake::SkipFastQuery
  end

  def test_after_install_拿到_notifier
    seen = nil
    notifier = install { |c| c.after_install { |n| seen = n } }

    assert_same notifier, seen
  end

  def test_裝完後設定凍結
    notifier = install
    config = notifier.super_airbrake_config

    assert config.frozen_config?
    assert_raises(SuperAirbrake::ConfigurationFrozen) { config.rule :web_not_found }
    assert_raises(SuperAirbrake::ConfigurationFrozen) { config.timeout = 3 }
  end

  def test_自訂_filter_可改_notice_或忽略
    notifier = install do |c|
      c.filter(:tag_site) { |notice| notice[:context][:site] = "main" }
      c.filter { |notice| notice.ignore! if notice.stash[:exception].message == "noise" }
    end

    assert_equal "main", notifier.refine(notifier.build_notice(StandardError.new))[:context][:site]
    assert ignored?(notifier, StandardError.new("noise"))
    assert_includes notifier.filter_names, :filter_1
  end

  def test_自訂_performance_filter
    notifier = install { |c| c.performance_filter(:drop_health) { |metric| metric.ignore! if metric.route == "/up" } }
    metric = Airbrake::Request.new(method: "GET", route: "/up", status_code: 200, timing: 5000)

    assert notifier.refine_metric(metric).ignored?
    assert_includes notifier.performance_filter_names, :drop_health
  end

  class HostFilter
    def initialize(options)
      @hosts = options[:hosts]
    end

    def call(notice)
      request = notice.stash[:rack_request]
      notice.ignore! if request && @hosts.include?(request.host)
    end
  end

  # 文件範例的寫法：initialize 用 keyword 參數（Ruby 3 不會自動把 Hash 轉成 keyword）
  class KeywordHostFilter
    def initialize(hosts:)
      @hosts = hosts
    end

    def call(notice)
      request = notice.stash[:rack_request]
      notice.ignore! if request && @hosts.include?(request.host)
    end
  end

  class NoisyHost < SuperAirbrake::Rule
    rule_name :noisy_host_test
    defaults hosts: []

    def call(notice)
      request = notice.stash[:rack_request]
      notice.ignore! if request && options[:hosts].include?(request.host)
    end
  end

  def test_use_掛物件或類別
    by_object = install { |c| c.use(->(notice) { notice.ignore! }, name: :drop_all) }
    assert ignored?(by_object, StandardError.new)

    by_class = install { |c| c.use HostFilter, hosts: ["x.example.com"] }
    assert ignored?(by_class, StandardError.new, rack_request: web_request(host: "x.example.com"))
    refute ignored?(by_class, StandardError.new, rack_request: web_request(host: "y.example.com"))

    by_keyword_class = install { |c| c.use KeywordHostFilter, name: :kw_host, weight: 5, hosts: ["x.example.com"] }
    assert ignored?(by_keyword_class, StandardError.new, rack_request: web_request(host: "x.example.com"))
    refute ignored?(by_keyword_class, StandardError.new, rack_request: web_request(host: "y.example.com"))
  end

  def test_register_自訂規則後用_rule_開啟
    SuperAirbrake.register(NoisyHost)
    notifier = install { |c| c.rule :noisy_host_test, hosts: ["x.example.com"] }

    assert ignored?(notifier, StandardError.new, rack_request: web_request(host: "x.example.com"))
    assert_equal :registered, notifier.super_airbrake_config.entry(:noisy_host_test).source
  end

  def test_register_沒有_rule_name_會報錯
    assert_raises(ArgumentError) { SuperAirbrake.register(Class.new(SuperAirbrake::Rule)) }
  end

  def test_weight_決定執行順序
    order = []
    notifier = install do |c|
      c.filter(:late, weight: -5) { |_| order << :late }
      c.filter(:early, weight: 50) { |_| order << :early }
    end
    notifier.refine(notifier.build_notice(StandardError.new))

    assert_equal [:early, :late], order
  end

  def test_safe_模式_規則出錯只寫_log_照常通報
    output = StringIO.new
    notifier = install do |c|
      c.logger = Logger.new(output)
      c.filter(:broken) { |_| raise "boom" }
    end
    notice = notifier.refine(notifier.build_notice(StandardError.new))

    refute notice.ignored?
    assert_match(/規則 broken 出錯：RuntimeError: boom/, output.string)
  end

  def test_safe_模式_效能規則出錯也不擋
    notifier = install { |c| c.performance_filter(:broken) { |_| raise "boom" } }

    notifier.refine_metric(breakdown(5000))
  end

  def test_safe_關閉時錯誤往外拋
    notifier = install do |c|
      c.safe = false
      c.filter(:broken) { |_| raise "boom" }
    end

    assert_raises(RuntimeError) { notifier.refine(notifier.build_notice(StandardError.new)) }
  end
end

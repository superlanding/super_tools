# frozen_string_literal: true

require "super_airbrake_helper"

# 每一條內建規則的行為，用 airbrake-ruby 真的 FilterChain 跑
class SuperAirbrakeBuiltinRulesTest < Minitest::Test
  include SuperAirbrakeTestHelpers

  # ── blocklist ──
  def test_blocklist_用_filter_parameters_部分比對並補上_authorization
    notifier = install { |c| c.rule :blocklist, filter_parameters: -> { [:passw, :token] } }
    params = { "user" => { "password" => "s", "name" => "王小明" }, "api_token" => "t", "Authorization" => "Bearer x", "page" => "2" }

    result = notifier.refine(notifier.build_notice(StandardError.new, params: params))[:params]

    assert_equal "[Filtered]", result["user"]["password"]
    assert_equal "[Filtered]", result["api_token"]
    assert_equal "[Filtered]", result["Authorization"]
    assert_equal "王小明", result["user"]["name"]
    assert_equal "2", result["page"]
  end

  def test_blocklist_filter_parameters_延後到第一次通報才讀
    keys = []
    notifier = install { |c| c.rule :blocklist, filter_parameters: -> { keys } }
    keys << :secret

    result = notifier.refine(notifier.build_notice(StandardError.new, params: { "secret_code" => "x" }))[:params]

    assert_equal "[Filtered]", result["secret_code"]
  end

  def test_blocklist_static_只用_keys_且可關掉_authorization
    notifier = install do |c|
      c.rule :blocklist, source: :static, authorization: false, keys: [/\Aemail\z/, :check_code], filter_parameters: -> { [:name] }
    end
    params = { "email" => "e", "my_email" => "m", "smilepay_check_code" => "c", "Authorization" => "a", "name" => "n" }

    result = notifier.refine(notifier.build_notice(StandardError.new, params: params))[:params]

    assert_equal({ "email" => "[Filtered]", "my_email" => "m", "smilepay_check_code" => "[Filtered]", "Authorization" => "a", "name" => "n" }, result)
  end

  def test_blocklist_normalize_regexp_原樣_symbol_轉成部分比對
    assert_equal [/passw/i, /foo/], SuperAirbrake::Rules::Blocklist.normalize([:passw, /foo/])
  end

  def test_blocklist_source_打錯字在設定時就報錯
    assert_raises(ArgumentError) { install { |c| c.rule :blocklist, source: :whatever } }
  end

  def test_blocklist_的_weight_是_負110_最後才跑
    notifier = install
    blocklist = notifier.filters.find { |f| f.name == :blocklist }

    assert_equal(-110, blocklist.weight)
  end

  # ── referer_blocklist ──
  def test_referer_的_query_遮得跟_context_url_一樣
    url = "https://admin.example.test/admins/password/edit?reset_password_token=R&locale=zh-TW"
    notifier = install { |c| c.rule :blocklist, filter_parameters: -> { [:token] } }
    notice = notifier.build_notice(StandardError.new)
    notice[:context].merge!(url: url, referer: url, headers: { "HTTP_REFERER" => url, "HTTP_USER_AGENT" => "UA" })

    notifier.refine(notice)

    filtered = "https://admin.example.test/admins/password/edit?reset_password_token=[Filtered]&locale=zh-TW"
    assert_equal filtered, notice[:context][:url]
    assert_equal filtered, notice[:context][:referer]
    assert_equal({ "HTTP_REFERER" => filtered, "HTTP_USER_AGENT" => "UA" }, notice[:context][:headers])
  end

  def test_referer_無效網址或沒有_query_照原樣
    notifier = install { |c| c.rule :blocklist, filter_parameters: -> { [:token] } }
    notice = notifier.build_notice(StandardError.new)
    notice[:context][:referer] = "https://example.test/a b?token=1"
    notice[:context][:headers] = { "HTTP_REFERER" => "https://example.test/plain" }

    notifier.refine(notice)

    assert_equal "https://example.test/a b?token=1", notice[:context][:referer]
    assert_equal "https://example.test/plain", notice[:context][:headers]["HTTP_REFERER"]
  end

  def test_referer_停用後不遮
    url = "https://example.test/x?token=R"
    notifier = install do |c|
      c.rule :blocklist, filter_parameters: -> { [:token] }
      c.disable :referer_blocklist
    end
    notice = notifier.build_notice(StandardError.new)
    notice[:context][:referer] = url

    notifier.refine(notice)

    assert_equal url, notice[:context][:referer]
  end

  # ── signal_exception ──
  def test_signal_exception_與_interrupt_不通報
    notifier = install

    assert ignored?(notifier, SignalException.new("TERM"))
    assert ignored?(notifier, Interrupt.new)
    refute ignored?(notifier, StandardError.new("boom"))
  end

  def test_signal_exception_停用後照報
    notifier = install { |c| c.disable :signal_exception }

    refute ignored?(notifier, SignalException.new("TERM"))
  end

  # ── invalid_mime ──
  def test_無效_mime_type_不通報_含子類別
    notifier = install

    assert ignored?(notifier, SuperAirbrakeTestApp::InvalidMimeType.new("bad"))
    assert ignored?(notifier, SuperAirbrakeTestApp::InvalidType.new("bad"))
  end

  def test_無效_mime_停用後照報
    notifier = install { |c| c.disable :invalid_mime }

    refute ignored?(notifier, SuperAirbrakeTestApp::InvalidMimeType.new("bad"))
  end

  # ── retryable_jobs ──
  def test_sidekiq_retry_還沒用完不通報_最後一次通報
    notifier = install

    assert ignored?(notifier, StandardError.new, params: { job: { "retry" => 5, "class" => "ExampleJob" } })
    assert ignored?(notifier, StandardError.new, params: { job: { "retry" => 5, "retry_count" => 3, "class" => "ExampleJob" } })
    refute ignored?(notifier, StandardError.new, params: { job: { "retry" => 5, "retry_count" => 4, "class" => "ExampleJob" } })
    refute ignored?(notifier, StandardError.new, params: { job: { "retry" => false, "class" => "ExampleJob" } })
  end

  def test_retryable_jobs_的_max_retries_參數
    notifier = install { |c| c.rule :retryable_jobs, max_retries: 2 }

    assert ignored?(notifier, StandardError.new, params: { job: { "retry" => 5, "retry_count" => 0 } })
    refute ignored?(notifier, StandardError.new, params: { job: { "retry" => 5, "retry_count" => 1 } })
  end

  def test_retryable_jobs_停用後_retry_期間也通報
    notifier = install { |c| c.disable :retryable_jobs }

    refute ignored?(notifier, StandardError.new, params: { job: { "retry" => 5, "class" => "ExampleJob" } })
  end

  def test_沒有載入_sidekiq_時不掛_retryable_jobs
    SuperAirbrake::Rules::RetryableJobs.stub(:available?, false) do
      notifier = install

      refute_includes notifier.filter_names, :retryable_jobs
    end
  end

  # ── web_not_found ──
  def test_web_not_found_預設關
    notifier = install

    refute ignored?(notifier, SuperAirbrakeTestApp::RecordNotFound.new, rack_request: web_request)
  end

  def test_web_not_found_網頁的_404_不通報
    notifier = install { |c| c.rule :web_not_found }

    assert ignored?(notifier, SuperAirbrakeTestApp::RecordNotFound.new, rack_request: web_request)
    assert ignored?(notifier, ActionController::RoutingError.new("No route"), rack_request: web_request)
    assert ignored?(notifier, SuperAirbrakeTestApp::MissingController.new, rack_request: web_request)
  end

  def test_web_not_found_job_與其他_4xx_照報
    notifier = install { |c| c.rule :web_not_found }

    refute ignored?(notifier, SuperAirbrakeTestApp::RecordNotFound.new)
    refute ignored?(notifier, ActionController::UnknownFormat.new, rack_request: web_request)
    refute ignored?(notifier, SuperAirbrakeTestApp::InvalidAuthenticityToken.new, rack_request: web_request)
    refute ignored?(notifier, RuntimeError.new("boom"), rack_request: web_request)
  end

  def test_web_not_found_參數_statuses_web_only_except
    notifier = install do |c|
      c.rule :web_not_found, statuses: [404, 406], web_only: false,
                             except: ->(notice) { notice.stash[:exception].message == "keep" }
    end

    assert ignored?(notifier, ActionController::UnknownFormat.new, rack_request: web_request)
    assert ignored?(notifier, SuperAirbrakeTestApp::RecordNotFound.new)
    refute ignored?(notifier, SuperAirbrakeTestApp::RecordNotFound.new("keep"), rack_request: web_request)
  end

  # ── current_session ──
  def test_current_session_附上_lambda_的結果
    notifier = install { |c| c.rule :current_session, with: -> { { user_id: 7 } } }

    assert_equal({ user_id: 7 }, notifier.refine(notifier.build_notice(StandardError.new))[:context][:current_session])
  end

  def test_current_session_可改_key
    notifier = install { |c| c.rule :current_session, with: -> { "Unknown User" }, key: :who }

    assert_equal "Unknown User", notifier.refine(notifier.build_notice(StandardError.new))[:context][:who]
  end

  def test_current_session_出錯時不附_照常通報
    notifier = install { |c| c.rule :current_session, with: -> { raise "boom" } }
    notice = notifier.refine(notifier.build_notice(StandardError.new))

    refute notice.ignored?
    assert_nil notice[:context][:current_session]
  end

  def test_current_session_預設關_沒給_with_會報錯
    assert_nil install.refine(install.build_notice(StandardError.new))[:context][:current_session]
    assert_raises(ArgumentError) { install { |c| c.rule :current_session } }
  end

  # ── performance_threshold ──
  def test_效能門檻_預設_1500ms
    notifier = install

    assert notifier.refine_metric(breakdown(1499)).ignored?
    refute notifier.refine_metric(breakdown(1500)).ignored?
  end

  def test_效能門檻_由設定決定
    notifier = install { |c| c.performance_threshold_ms = 4000 }

    assert notifier.refine_metric(breakdown(3999)).ignored?
    refute notifier.refine_metric(breakdown(4000)).ignored?
  end

  def test_效能門檻_規則參數優先於設定
    notifier = install do |c|
      c.performance_threshold_ms = 4000
      c.rule :performance_threshold, threshold_ms: 100
    end

    refute notifier.refine_metric(breakdown(200)).ignored?
  end

  def test_效能門檻_停用後全部上報
    notifier = install { |c| c.disable :performance_threshold }

    refute notifier.refine_metric(breakdown(1)).ignored?
  end

  # ── proxy_timeout ──
  def test_proxy_timeout_預設關_再慢也不另發錯誤
    notifier = install

    refute notifier.refine_metric(breakdown(200_000)).ignored?
    assert_empty notifier.notified
  end

  def test_proxy_timeout_超過門檻另發一筆錯誤
    notifier = install { |c| c.rule :proxy_timeout, threshold_ms: 180_000, error_class: SuperAirbrakeTestApp::ProxyTimeoutError }

    notifier.refine_metric(breakdown(179_999))
    assert_empty notifier.notified

    notifier.refine_metric(breakdown(185_432.4))
    assert_equal 1, notifier.notified.size
    notice = notifier.notified.first
    assert_equal "SuperAirbrakeTestApp::ProxyTimeoutError", notice[:errors].first[:type]
    assert_equal "用時 185,432ms (超過 kamal proxy timeout 180s)", notice[:errors].first[:message]
    assert_equal "/orders(.:format)", notice[:context][:route]
    assert_equal "/orders(.:format)", notice[:context][:url]
    assert_equal({ timing_ms: 185_432, db_ms: 12, view_ms: 31, request_time: Time.utc(2026, 11, 19, 14, 0) }, notice[:params])
  end

  def test_proxy_timeout_url_帶上網域
    notifier = install { |c| c.rule :proxy_timeout, threshold_ms: 180_000, error_class: SuperAirbrakeTestApp::ProxyTimeoutError }

    notifier.refine_metric(breakdown(185_000, host: "api.example.com"))

    assert_equal "http://api.example.com/orders(.:format)", notifier.notified.first[:context][:url]
  end

  def test_proxy_timeout_只看_performance_breakdown
    notifier = install { |c| c.rule :proxy_timeout, threshold_ms: 180_000, error_class: SuperAirbrakeTestApp::ProxyTimeoutError }

    notifier.refine_metric(Airbrake::Request.new(method: "GET", route: "/orders", status_code: 200, timing: 200_000))

    assert_empty notifier.notified
  end

  def test_proxy_timeout_缺參數或_via_不支援會報錯
    assert_raises(ArgumentError) { install { |c| c.rule :proxy_timeout, threshold_ms: 1 } }
    assert_raises(ArgumentError) do
      install { |c| c.rule :proxy_timeout, threshold_ms: 1, error_class: StandardError, via: :notifications }
    end
  end
end

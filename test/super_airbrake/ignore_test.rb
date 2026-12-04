# frozen_string_literal: true

require "super_airbrake_helper"

# c.ignore 的條件：條件之間 AND、陣列內 OR、常數用字串
class SuperAirbrakeIgnoreTest < Minitest::Test
  include SuperAirbrakeTestHelpers

  # 一頁商店 PR #2344：只忽略後台（Admin::BaseController 且 admin/ 底下）的 RecordNotFound
  def landing_admin_not_found
    install do |c|
      c.ignore "ActiveRecord::RecordNotFound", name: :admin_not_found,
               controller: "Admin::BaseController", controller_path: %r{\Aadmin/}
    end
  end

  def test_2344_後台的_record_not_found_忽略
    assert ignored?(landing_admin_not_found, SuperAirbrakeTestApp::RecordNotFound.new, controller: Admin::OrdersController.new)
  end

  def test_2344_前台同名_orders_controller_照報
    refute ignored?(landing_admin_not_found, SuperAirbrakeTestApp::RecordNotFound.new, controller: Api::OrdersController.new)
  end

  def test_2344_admin_payment_金流回呼不繼承後台_照報
    refute ignored?(landing_admin_not_found, SuperAirbrakeTestApp::RecordNotFound.new, controller: Admin::Payment::BillingsController.new)
  end

  def test_2344_system_後台雖繼承_admin_base_但路徑不是_admin_照報
    refute ignored?(landing_admin_not_found, SuperAirbrakeTestApp::RecordNotFound.new, controller: System::OrdersController.new)
  end

  def test_2344_後台的其他例外照報
    refute ignored?(landing_admin_not_found, RuntimeError.new("boom"), controller: Admin::OrdersController.new)
  end

  def test_2344_job_或沒有_controller_的_request_照報
    notifier = landing_admin_not_found

    refute ignored?(notifier, SuperAirbrakeTestApp::RecordNotFound.new)
    refute ignored?(notifier, SuperAirbrakeTestApp::RecordNotFound.new, rack_request: web_request)
  end

  def test_例外可給類別_字串_祖先名稱_陣列是_or
    assert ignored?(install { |c| c.ignore ArgumentError }, ArgumentError.new)
    assert ignored?(install { |c| c.ignore "StandardError" }, KeyError.new)
    notifier = install { |c| c.ignore "KeyError", "IndexError" }
    assert ignored?(notifier, IndexError.new)
    refute ignored?(notifier, ArgumentError.new)
  end

  def test_字串常數不存在也不會出錯
    refute ignored?(install { |c| c.ignore "No::Such::Error", controller: "No::SuchController" }, StandardError.new,
                    controller: Admin::OrdersController.new)
  end

  def test_沒給例外時只看條件
    notifier = install { |c| c.ignore path: "/healthz" }

    assert ignored?(notifier, RuntimeError.new, rack_request: web_request(path: "/healthz/deep"))
    refute ignored?(notifier, RuntimeError.new, rack_request: web_request(path: "/orders"))
  end

  def test_條件之間是_and
    notifier = install { |c| c.ignore RuntimeError, host: "api.example.com", path: "/v1" }

    assert ignored?(notifier, RuntimeError.new, rack_request: web_request(host: "api.example.com", path: "/v1/x"))
    refute ignored?(notifier, RuntimeError.new, rack_request: web_request(host: "www.example.com", path: "/v1/x"))
    refute ignored?(notifier, RuntimeError.new, rack_request: web_request(host: "api.example.com", path: "/v2"))
  end

  def test_同一條件陣列是_or_regexp_也可以
    notifier = install { |c| c.ignore host: ["a.example.com", /\Ab\./] }

    assert ignored?(notifier, RuntimeError.new, rack_request: web_request(host: "a.example.com"))
    assert ignored?(notifier, RuntimeError.new, rack_request: web_request(host: "b.example.com"))
    refute ignored?(notifier, RuntimeError.new, rack_request: web_request(host: "c.example.com"))
  end

  def test_status_與_web
    notifier = install { |c| c.ignore status: [404, 422], web: true }

    assert ignored?(notifier, ActionController::RoutingError.new("x"), rack_request: web_request)
    assert ignored?(notifier, SuperAirbrakeTestApp::InvalidAuthenticityToken.new, rack_request: web_request)
    refute ignored?(notifier, ActionController::RoutingError.new("x"))
    refute ignored?(notifier, RuntimeError.new, rack_request: web_request)
  end

  def test_web_false_只管背景
    notifier = install { |c| c.ignore RuntimeError, web: false }

    assert ignored?(notifier, RuntimeError.new)
    refute ignored?(notifier, RuntimeError.new, rack_request: web_request)
  end

  def test_controller_path_字串是前綴
    notifier = install { |c| c.ignore controller_path: "admin/" }

    assert ignored?(notifier, RuntimeError.new, controller: Admin::OrdersController.new)
    refute ignored?(notifier, RuntimeError.new, controller: System::OrdersController.new)
    refute ignored?(notifier, RuntimeError.new)
  end

  def test_message_字串是包含_regexp_是比對
    notifier = install { |c| c.ignore message: ["Broken pipe", /\Atimeout/i] }

    assert ignored?(notifier, IOError.new("write: Broken pipe"))
    assert ignored?(notifier, IOError.new("Timeout after 5s"))
    refute ignored?(notifier, IOError.new("closed"))
  end

  def test_job_比對_sidekiq_與_active_job
    notifier = install { |c| c.ignore Timeout::Error, job: ["SyncJob", /\AReport/] }

    assert ignored?(notifier, Timeout::Error.new, params: { job: { "class" => "SyncJob" } })
    assert ignored?(notifier, Timeout::Error.new, params: { job: { "class" => "ActiveJob::QueueAdapters::SidekiqAdapter::JobWrapper", "wrapped" => "ReportJob" } })
    assert ignored?(notifier, Timeout::Error.new, params: { job_class: "SyncJob" })
    refute ignored?(notifier, Timeout::Error.new, params: { job: { "class" => "OtherJob" } })
    refute ignored?(notifier, Timeout::Error.new)
  end

  def test_if_unless_與_block
    with_if = install { |c| c.ignore RuntimeError, if: ->(n) { n.stash[:exception].message == "x" } }
    assert ignored?(with_if, RuntimeError.new("x"))
    refute ignored?(with_if, RuntimeError.new("y"))

    with_block = install { |c| c.ignore(RuntimeError) { |n| n.stash[:exception].message == "x" } }
    assert ignored?(with_block, RuntimeError.new("x"))

    with_unless = install { |c| c.ignore RuntimeError, unless: ->(n) { n.stash[:exception].message == "keep" } }
    assert ignored?(with_unless, RuntimeError.new("drop"))
    refute ignored?(with_unless, RuntimeError.new("keep"))
  end

  def test_不認得的條件與_block_if_重複會報錯
    assert_raises(ArgumentError) { install { |c| c.ignore RuntimeError, controler: "Typo" } }
    assert_raises(ArgumentError) { install { |c| c.ignore(RuntimeError, if: ->(_) { true }) { true } } }
  end

  def test_名稱自動編號_可自訂
    notifier = install do |c|
      c.ignore RuntimeError
      c.ignore ArgumentError
      c.ignore KeyError, name: :keys
    end

    assert_equal [:ignore_1, :ignore_2, :keys], notifier.filter_names.last(3)
  end
end

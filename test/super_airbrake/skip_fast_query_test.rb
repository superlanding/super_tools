# frozen_string_literal: true

require "super_airbrake_helper"
require "airbrake/rails/active_record_subscriber"

# query_stats = :skip_fast：門檻以下的 SQL 不抓呼叫堆疊、不送 notify_query
class SuperAirbrakeSkipFastQueryTest < Minitest::Test
  include SuperAirbrakeTestHelpers

  def setup
    SuperAirbrake::Testing.install do |c|
      c.performance_threshold_ms = 1500
      c.query_stats = :skip_fast
    end
    @query_stats = Airbrake::Config.instance.query_stats
    Airbrake::Config.instance.query_stats = true
    Airbrake::Rack::RequestStore[:routes] = { "/pages/:page_id/orders(.:format)" => { method: "GET" } }
    @subscriber = Airbrake::Rails::ActiveRecordSubscriber.new
  end

  def teardown
    Airbrake::Rack::RequestStore.clear
    Airbrake::Config.instance.query_stats = @query_stats
    SuperAirbrake::SkipFastQuery.threshold_ms = nil
  end

  def sql_event(ms)
    start = Time.now
    ["sql.active_record", start, start + ms / 1000.0, "id", { sql: "SELECT 1", name: "Order Load" }]
  end

  def test_門檻以下_不送_notify_query
    calls = []
    Airbrake.stub(:notify_query, ->(info) { calls << info }) { @subscriber.call(*sql_event(1499.9)) }

    assert_empty calls
  end

  def test_門檻以上_照舊帶_sql_與耗時上報
    calls = []
    Airbrake.stub(:notify_query, ->(info) { calls << info }) { @subscriber.call(*sql_event(1500)) }

    assert_equal 1, calls.size
    assert_equal "/pages/:page_id/orders(.:format)", calls.first[:route]
    assert_equal "SELECT 1", calls.first[:query]
    assert_operator calls.first[:timing], :>=, 1500
  end

  def test_threshold_為_nil_時不攔
    SuperAirbrake::SkipFastQuery.threshold_ms = nil
    calls = []
    Airbrake.stub(:notify_query, ->(info) { calls << info }) { @subscriber.call(*sql_event(1)) }

    assert_equal 1, calls.size
  end
end

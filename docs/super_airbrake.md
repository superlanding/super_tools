# SuperAirbrake 使用教學

把 Airbrake 的設定與 filter（遮罩敏感資料、忽略雜訊、效能門檻、proxy timeout、登入者資訊…）收成一份 DSL，讓一頁商店（landing）、火箭快遞（xdelivery）、EIP 共用同一套規則，不再各自複製 `airbrake_helper.rb`。

- 每條規則都有穩定的名稱，可以單獨 `rule`（開＋調參數）、`enable`、`disable`、`replace`。
- 專案自訂的規則用 `ignore`／`filter`／`performance_filter`／`use`／`register` 加，不用改 gem。
- 所有規則都包一層 rescue（`safe = true`）：規則自己出錯只寫 log，照常通報。
- `SuperAirbrake.explain` 一次印出目前掛了哪些規則與參數。

## 目錄

1. [安裝與載入](#1-安裝與載入)
2. [最小設定](#2-最小設定)
3. [DSL 參考](#3-dsl-參考)
4. [內建規則](#4-內建規則)
5. [`c.ignore`：宣告式忽略](#5-cignore宣告式忽略)
6. [自訂規則：filter／performance_filter／use／register／replace](#6-自訂規則)
7. [三個專案的 initializer 範例](#7-三個專案的-initializer-範例)
8. [除錯：rules／explain](#8-除錯rulesexplain)
9. [測試](#9-測試)
10. [相容性與 landing（2.x 線）](#10-相容性與-landing2x-線)
11. [Airbrake filter 執行順序（進階）](#11-airbrake-filter-執行順序進階)

## 1. 安裝與載入

`airbrake` **不是** super_tools 的硬相依，`require "super_tools"` 也**不會**載入 SuperAirbrake。專案自己的 Gemfile 本來就有 airbrake：

```ruby
# Gemfile
gem "airbrake"      # 支援 13.0.1 ～ 13.x（airbrake-ruby 6.1 ～ 6.x）
gem "super_tools"
```

在 initializer 明確載入：

```ruby
# config/initializers/airbrake.rb
require "super_airbrake"
```

沒裝 airbrake 時 `require "super_airbrake"` 會丟出說明清楚的 `LoadError`。

## 2. 最小設定

```ruby
require "super_airbrake"

SuperAirbrake.configure do |c|
  c.project_id  = ENV["AIRBRAKE_PROJECT_ID"]
  c.project_key = ENV["AIRBRAKE_PROJECT_KEY"]
end
```

這樣就會得到「預設開」的規則：敏感 key 遮罩（Rails `filter_parameters`＋`Authorization`）、Referer query 遮罩、`SignalException` 不報、無效 MIME 不報、Sidekiq 重試期間不報、效能事件低於 1500ms 不報。

`configure` 結束時依序做：

1. `project_id` 與 `project_key` **都有值**才呼叫 `Airbrake.configure`（含 `c.airbrake` 區塊），並設 `ENV["REVISION"] ||= app_version`（給 `rake airbrake:deploy`；可用 `sync_revision_env = false` 關掉）。沒有憑證時只掛 filter，Airbrake 本來就不會送。
2. 套用 `query_stats`（不論有沒有憑證）。
3. 依宣告順序把開著的規則掛到 `Airbrake.add_filter`／`add_performance_filter`。
4. 執行 `after_install` hooks。
5. 凍結設定：之後再改會丟 `SuperAirbrake::ConfigurationFrozen`。

同一個 process 再呼叫一次 `SuperAirbrake.configure` 會丟 `SuperAirbrake::AlreadyConfigured`（避免重複掛 filter）。

## 3. DSL 參考

### 3.1 連線與環境

| 設定 | 預設值 | 說明 |
| --- | --- | --- |
| `project_id` | 無 | 從 ENV／Figaro／Setting 帶入，不要寫死 |
| `project_key` | 無 | 同上；與 `project_id` 任一為空就不呼叫 `Airbrake.configure` |
| `environment` | `Rails.env` | |
| `ignore_environments` | `%w[development test]` | |
| `root_directory` | `Rails.root` | |
| `logger` | `Airbrake::Rails.logger`（沒有 `Rails.root` 時用 `Rails.logger`） | |
| `timeout` | 不設（用 Airbrake 預設） | |
| `app_version` | `ENV["APP_REVISION"].presence` | |
| `sync_revision_env` | `true` | 有憑證時 `ENV["REVISION"] \|\|= app_version` |
| `performance_stats` | 不設（用 Airbrake 預設） | `true`／`false` |
| `query_stats` | 不設 | `nil`（不碰）、`true`、`false`（關掉 APM queries）、`:skip_fast`（低於門檻的 SQL 不記錄、不抓堆疊） |
| `performance_threshold_ms` | `1500` | 效能事件（含 `:skip_fast` 的 SQL）低於此毫秒數不上報 |
| `safe` | `true` | `false` 時規則出錯直接拋出（測試用） |

規則：**沒設 → 用上表的預設；明確設成 `nil` → 不碰 Airbrake 自己的預設**（例如 `c.app_version = nil`）。

逃生門：gem 沒包到的 Airbrake 選項，用 `c.airbrake` 直接拿 `Airbrake::Config`（只在有憑證、呼叫 `Airbrake.configure` 時執行）：

```ruby
c.airbrake do |a|
  a.code_hunks = false
  a.blocklist_keys << /card_number/   # 一般請用 c.rule :blocklist, keys: [...]
end
```

### 3.2 規則開關

```ruby
c.rule    :web_not_found                      # 開啟（預設關的規則）
c.rule    :blocklist, keys: [/card_number/]   # 開啟並調參數；沒給的參數沿用預設
c.enable  :invalid_mime
c.disable :referer_blocklist
c.replace :signal_exception do |notice|       # 整條換掉，名稱保留（explain 會顯示 replaced）
  notice.ignore! if notice.stash[:exception].is_a?(SignalException) && !Rails.env.production?
end
```

不認得的規則名稱會丟 `SuperAirbrake::UnknownRule`；缺必填參數（例如 `:current_session` 沒給 `with:`）在 `c.rule` 當下就丟 `ArgumentError`。

### 3.3 專案自訂

```ruby
c.ignore(*exceptions, **conditions, &block)                 # 見第 5 節
c.filter(name = nil, weight: 0) { |notice| ... }            # notice.ignore! 或修改 notice
c.performance_filter(name = nil, weight: 0) { |metric| ... }
c.use(filter_or_class, name: nil, weight: nil, kind: nil, **options)
c.after_install { |notifier| ... }                          # notifier 預設是 ::Airbrake
```

沒給 `name` 時自動命名為 `ignore_1`、`filter_1`、`use_1`…；名稱重複會丟 `ArgumentError`。

## 4. 內建規則

| 規則名 | 種類 | 預設 | 參數（預設值） | 作用 |
| --- | --- | --- | --- | --- |
| `:blocklist` | notice | **開** | `source: :rails_filter_parameters`、`keys: []`、`authorization: true`、`filter_parameters: nil` | 遮掉 params／session／headers／context 裡的敏感 key（Airbrake `KeysBlocklist`） |
| `:referer_blocklist` | notice | **開** | 無（沿用 `:blocklist` 的 keys） | 遮掉 `context.referer` query string 裡的敏感 key（例如 `reset_password_token`） |
| `:signal_exception` | notice | **開** | `exceptions: ["SignalException"]` | 部署／重啟時的 `SIGTERM` 不報 |
| `:invalid_mime` | notice | **開** | `exceptions: ["ActionDispatch::Http::MimeNegotiation::InvalidType", "Mime::Type::InvalidMimeType"]` | 爬蟲亂送 `Accept`／`Content-Type` 不報 |
| `:retryable_jobs` | notice | **開**（有載入 `Airbrake::Sidekiq` 才掛） | `max_retries: nil`（nil = 用 job 自己的 `retry`） | Sidekiq 重試期間不報，次數用完才報 |
| `:performance_threshold` | performance | **開** | `threshold_ms: nil`（nil = 用 `c.performance_threshold_ms`） | 效能事件低於門檻不上報 |
| `:web_not_found` | notice | 關 | `statuses: [404]`、`web_only: true`、`except: nil` | 網頁請求裡 Rails 回 404 的例外不報（依 `rescue_responses`，含專案自己加的對應） |
| `:current_session` | notice | 關 | `with:`（**必填**，`-> { Hash or String }`）、`key: :current_session` | 把登入者資訊放到 `notice[:context][key]`；lambda 出錯就不附、照常通報 |
| `:proxy_timeout` | performance | 關 | `threshold_ms:`（**必填**）、`error_class:`（**必填**）、`via: :performance_filter` | request 用時超過 proxy timeout 時，另發一筆 `error_class` 錯誤通報（需 `performance_stats` 開著） |

### `:blocklist` 細節

- `source: :rails_filter_parameters`：讀 `Rails.application.config.filter_parameters`，**延後到第一次通報才讀**（initializer 比 `filter_parameter_logging.rb` 早載入）。
- `source: :static`：只用 `keys`。
- `keys`：Regexp 原樣；String／Symbol 轉成**不分大小寫的部分比對**（Airbrake 原生對 String／Symbol 是完全相等，`:passw` 擋不到 `password`）。
- `authorization: true`：補上 `/authorization/i`（`filter_parameters` 通常沒有涵蓋 `Authorization` header）。
- `filter_parameters:`：取代 Rails 的 `filter_parameters` 來源（陣列或 lambda），通常只有測試會用到。

```ruby
c.rule :blocklist, keys: [:card_number, /\Acvv\z/i]
c.rule :blocklist, source: :static, authorization: false, keys: [/password/i, /token/i]
```

### `:web_not_found` 細節

```ruby
c.rule :web_not_found                                   # 網頁 404 不報；job 裡的 RecordNotFound 照報
c.rule :web_not_found, statuses: [404, 422]
c.rule :web_not_found, except: ->(notice) { notice.stash[:rack_request].path.start_with?("/api/") }
```

`ActionDispatch::MissingController` 這類 Rails 預設沒有對應 404 的例外，專案在 `config.action_dispatch.rescue_responses` 加上 `:not_found` 之後就會一起被忽略。

### `:proxy_timeout` 細節

```ruby
class RequestOverProxyTimeout < StandardError; end

c.performance_stats = true
c.rule :proxy_timeout, threshold_ms: 180_000, error_class: RequestOverProxyTimeout
```

通報內容：訊息 `用時 181,234ms (超過 kamal proxy timeout 180s)`；`context` 帶 `httpMethod`、`route`、`url`（含網域）、`responseType`；`params` 帶 `timing_ms`、`db_ms`、`view_ms`、`request_time`。只看 `Airbrake::PerformanceBreakdown`（沒碰 DB 也沒 render 的 request 不會產生它）。

## 5. `c.ignore`：宣告式忽略

```ruby
c.ignore(*exceptions,                         # 例外類別或名稱字串，可多個；不給 = 任何例外
         status:          404,                # Integer／Array：Rails 對這個例外回的 HTTP status
         web:             true,               # true = 只管網頁請求；false = 只管 job／背景
         controller:      "Admin::BaseController",   # controller 實例的類別或祖先（字串／類別／陣列）
         controller_path: %r{\Aadmin/},       # String = 前綴；Regexp；Array
         path:            %r{\A/api/},        # request path：String = 前綴；Regexp；Array
         host:            /\Aapi\./,          # request host：String = 完全相等；Regexp；Array
         message:         /Pattern/,          # 例外訊息：String = 包含；Regexp；Array
         job:             "SyncXxxJob",       # Sidekiq／ActiveJob 類別名稱：String = 完全相等；Regexp；類別
         if:              ->(notice) { ... }, # 回 true 才忽略（也可以直接給 block）
         unless:          ->(notice) { ... }, # 回 true 就不忽略（白名單）
         name:            :admin_not_found,   # 顯示在 explain／log 的名稱
         weight:          0)                  # Airbrake filter 的 weight
```

- 條件之間是 **AND**；同一個條件給陣列是 **OR**。
- 例外與 controller **建議給字串**：比對的是類別與祖先的名稱，不會觸發 autoload（initializer 跑的時候 `Admin::BaseController` 可能還沒載入）。
- 不認得的條件名稱會在設定當下丟 `ArgumentError`。

範例：

```ruby
# landing PR #2344：後台的 RecordNotFound 不報；金流回呼（admin/payment 不繼承 Admin::BaseController）、
# system/（繼承 Admin::BaseController 但 path 不是 admin/）、前台、job 照報
c.ignore "ActiveRecord::RecordNotFound", name: :admin_not_found,
         controller: "Admin::BaseController", controller_path: %r{\Aadmin/}

# 某個 job 的 Timeout 不報
c.ignore "Timeout::Error", job: "SyncInventoryJob"

# 多個例外、訊息比對
c.ignore "Net::ReadTimeout", "Net::OpenTimeout", message: ["api.example.com", /sandbox/]

# API 以外的 404
c.ignore status: 404, web: true, unless: ->(notice) { notice.stash[:rack_request].path.start_with?("/api/") }

# 用 block 寫其他條件
c.ignore("ActionController::InvalidAuthenticityToken", name: :bot_csrf) do |notice|
  notice.stash[:rack_request].user_agent.to_s =~ /bot/i
end
```

## 6. 自訂規則

### `c.filter`／`c.performance_filter`

```ruby
c.filter(:tag_tenant) do |notice|
  notice[:context][:tenant] = Current.tenant&.slug
end

c.performance_filter(:skip_health) do |metric|
  metric.ignore! if metric.respond_to?(:route) && metric.route == "/up(.:format)"
end
```

### `c.use`：掛一個物件或類別

```ruby
class NoisyHostFilter
  def initialize(hosts:)
    @hosts = hosts
  end

  def call(notice)
    request = notice.stash[:rack_request]
    notice.ignore! if request && @hosts.include?(request.host)
  end
end

c.use NoisyHostFilter, name: :noisy_host, hosts: %w[staging.example.com]   # 類別：用 options new 出來
c.use NoisyHostFilter.new(hosts: %w[x.com]), name: :noisy_host_2           # 物件：直接掛
c.use ->(metric) { metric.ignore! if metric.timing < 10 }, kind: :performance, name: :tiny
```

### `SuperAirbrake::Rule` ＋ `register`：做成可開關的具名規則

```ruby
# app/lib/airbrake_rules/noisy_host.rb
class NoisyHost < SuperAirbrake::Rule
  rule_name :noisy_host
  defaults  hosts: []
  # kind :performance           # 效能事件規則
  # enabled_by_default true     # register 後不用 c.rule 就開
  # required_options :hosts     # 必填參數

  def call(notice)
    request = notice.stash[:rack_request]
    notice.ignore! if request && options[:hosts].include?(request.host)
  end
end

SuperAirbrake.register(NoisyHost)

SuperAirbrake.configure do |c|
  c.rule :noisy_host, hosts: %w[x.com]
end
```

需要在掛上去之前拿 notifier 或其他規則的資料時，覆寫 `build(installer)`（回傳要掛的 filter；回 `nil` 表示不掛）。

### `c.replace`：換掉內建規則

```ruby
c.replace :signal_exception, MySignalRule                # Rule 子類別：沿用原本的 options
c.replace :web_not_found, ->(notice) { ... }             # 任何 respond_to?(:call) 的物件
c.replace(:current_session) { |notice| notice[:context][:user] = "system" }
```

### `c.after_install`

規則都掛好之後執行，例如訂閱 `ActiveSupport::Notifications`：

```ruby
c.after_install do |notifier|
  ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*args| ... }
end
```

## 7. 三個專案的 initializer 範例

以下是「行為零變更」的遷移寫法（遷移 PR 另外開，這個 gem PR 不改任何專案）。

### landing（一頁商店）

```ruby
require "super_airbrake"

SuperAirbrake.configure do |c|
  c.project_id  = Figaro.env.AIRBRAKE_PROJECT_ID
  c.project_key = Figaro.env.AIRBRAKE_PROJECT_KEY
  c.ignore_environments      = %i[development test staging]
  c.performance_stats        = (Figaro.env.domain == "app.super-landing.com")
  c.performance_threshold_ms = 1500
  c.query_stats              = :skip_fast          # 取代 patch_airbrake_skip_fast_query.rb

  # 靜態清單（今天的 AIRBRAKE_BLOCKLIST_KEYS）；不補 authorization 以維持現狀
  c.rule :blocklist, source: :static, authorization: false, keys: [
    /password/i, /token/i, /secret/i, /access_?key/i, /key\z/i, /hash_?(iv|[ab]\d)/i, /check_?code/i,
    /\AHTTP_COOKIE\z/, /\Awarden\./, /\Asession_id\z/, /\Aemail\z/, /\Alogin\z/
  ]

  c.disable :invalid_mime       # 今天 landing 沒有，之後評估開啟
  c.disable :retryable_jobs     # individual_partial 有 retry: 5，開了會吞掉重試期間的通報

  # 嚴格零變更：今天 landing 沒送 app_version
  c.app_version       = nil
  c.sync_revision_env = false

  # PR #2344：後台 RecordNotFound 不通報
  c.ignore "ActiveRecord::RecordNotFound", name: :admin_not_found,
           controller: "Admin::BaseController", controller_path: %r{\Aadmin/}

  # 留在 landing：Notifications 版 proxy timeout（50 秒抓 backtrace）
  c.after_install do
    ActiveSupport::Notifications.subscribe("start_processing.action_controller") do |*args|
      RequestOverProxyTimeout.watch(ActiveSupport::Notifications::Event.new(*args).payload)
    end
    ActiveSupport::Notifications.subscribe("process_action.action_controller") do |*args|
      RequestOverProxyTimeout.check(ActiveSupport::Notifications::Event.new(*args))
    end
  end
end
```

### xdelivery（火箭快遞）

```ruby
require "super_airbrake"

# 與 config/deploy.production.yml 的 proxy response_timeout 同步
class RequestOverProxyTimeout < StandardError
  THRESHOLD_MS = 180_000
end

SuperAirbrake.configure do |c|
  c.project_id  = Figaro.env.AIRBRAKE_PROJECT_ID
  c.project_key = Figaro.env.AIRBRAKE_PROJECT_KEY
  c.ignore_environments      = %i[development test staging]
  c.timeout                  = 10
  c.performance_stats        = true
  c.performance_threshold_ms = 4000

  c.rule :web_not_found
  c.rule :proxy_timeout, threshold_ms: RequestOverProxyTimeout::THRESHOLD_MS, error_class: RequestOverProxyTimeout
  c.rule :current_session, with: -> {
    user = Current.user
    user ? { user_id: user.id, email: user.email, username: user.username, nickname: user.nickname } : "Unknown User"
  }

  c.disable :referer_blocklist          # 今天沒有；開了是資安加分，另案處理
end
```

### EIP

```ruby
require "super_airbrake"

SuperAirbrake.configure do |c|
  c.project_id  = Setting.airbrake_project_id  if Setting.airbrake_project_id?
  c.project_key = Setting.airbrake_project_key if Setting.airbrake_project_key?
  c.performance_stats        = true
  c.performance_threshold_ms = 1500
  c.query_stats              = false     # ActiveRecordSubscriber 對每句 SQL 呼叫 Kernel.caller 太貴

  c.rule :web_not_found
  c.rule :current_session, with: -> {
    if (user = Current.user)
      employee = user.employee
      { user_id: user.id, email: user.email, no: employee.employee_no, fullname: employee.fullname,
        dept_name: employee.dept_name, title: employee.dept_title }
    else
      "Unknow User"
    end
  }

  c.disable :referer_blocklist           # 同 xdelivery
end
```

## 8. 除錯：rules／explain

```ruby
SuperAirbrake.configured?   # => true
SuperAirbrake.rules
# => [{ name: :blocklist, kind: :notice, enabled: true, source: :builtin, options: {...} }, ...]
puts SuperAirbrake.explain
# SuperAirbrake 規則（依註冊順序）：
#   [開] blocklist              notice      builtin   source=:static, keys=[...], authorization=false
#   [關] invalid_mime           notice      builtin   exceptions=[...]
#   [開] admin_not_found        notice      custom    matcher=ActiveRecord::RecordNotFound controller="Admin::BaseController" ...
# 設定：performance_threshold_ms=1500, query_stats=:skip_fast, ...
puts SuperAirbrake.config.performance_threshold_ms
```

`source` 的值：`builtin`（內建）、`registered`（專案 `register` 的）、`replaced`（被 `replace` 換掉）、`custom`（`ignore`／`filter`／`use`）。

## 9. 測試

`super_airbrake/testing` 提供不碰全域 `Airbrake` 的 notifier，用 airbrake-ruby 真的 `FilterChain` 跑規則（含 weight 排序）：

```ruby
require "super_airbrake/testing"

notifier = SuperAirbrake::Testing.install do |c|
  c.rule :web_not_found
  c.ignore "ActiveRecord::RecordNotFound", controller: "Admin::BaseController"
end

notice = notifier.build_notice(ActiveRecord::RecordNotFound.new, controller: Admin::OrdersController.new)
assert notifier.refine(notice).ignored?

notice = notifier.build_notice(RuntimeError.new("boom"), params: { job: { "class" => "SyncJob" } })
refute notifier.refine(notice).ignored?

notifier.filter_names                         # 掛上去的 filter 名稱
notifier.super_airbrake_config.explain        # 這份設定的 explain
```

- 想讓規則錯誤直接拋出：`c.safe = false`。
- 要測真正的 `SuperAirbrake.configure`：`SuperAirbrake.configure(notifier: fake, airbrake_config: Airbrake::Config.new) { ... }`，測完呼叫 `SuperAirbrake.reset!`（只清設定，已掛到 notifier 的 filter 不會拿掉）。

在 super_tools 裡跑 SuperAirbrake 自己的測試：

```bash
# 現代環境（與其他工具同一組 gemfile）
BUNDLE_GEMFILE=gemfiles/ruby_3.4_rails_8.1.gemfile bundle exec rake super_airbrake

# 舊環境（對齊 landing：Ruby 2.6.7 / Rails 5.2.8 / airbrake 13.0.1 / airbrake-ruby 6.1.0 / Sidekiq 5.2.8）
BUNDLE_GEMFILE=gemfiles/super_airbrake_legacy.gemfile bundle exec rake super_airbrake
```

## 10. 相容性與 landing（2.x 線）

| 環境 | Ruby | Rails | airbrake／airbrake-ruby | 狀態 |
| --- | --- | --- | --- | --- |
| landing | 2.6.7 | 5.2.8 | 13.0.1／6.1.0 | CI `super_airbrake_legacy` job |
| super_tools CI 矩陣 | 2.7 ～ 3.4 | 6.1 ～ 8.1 | 13.x／6.x | CI `test` job（`rake t super_airbrake`） |
| xdelivery／EIP | 4.0.10 | 8.1 | 13.0.5／6.2.x | 本機驗證 |

- `lib/super_airbrake/` 用 Ruby 2.6 相容語法，只依賴 `airbrake`、`active_support`（`actionpack` 有載入時才用 `ExceptionWrapper` 判斷 status），不依賴 super_tools 的其他模組。
- super_tools 4.x 要求 Ruby >= 2.7、Rails >= 6.1，**landing 不能直接升到 4.x**。landing 的用法是 2.x 回植線：從 landing 目前鎖的 `feat-beyond-modal`（2.0.0）開 `release-2.x`，把 `lib/super_airbrake.rb`、`lib/super_airbrake/`、測試與 `gemfiles/super_airbrake_legacy.gemfile` **原封不動**搬過去，版號 2.1.0 並打 tag `v2.1.0`，landing 的 Gemfile 改成 `tag: "v2.1.0"`。兩條線的 `lib/super_airbrake/` 保持 byte-for-byte 相同。

## 11. Airbrake filter 執行順序（進階）

- airbrake-ruby 的 `FilterChain` 依 `weight` 由大到小執行；遇到第一個 `ignore!` 就停。
- Airbrake 自己的 filter（gem root、git 資訊、context、exception attributes…）weight 約 95 ～ 130，先跑。
- SuperAirbrake 的規則預設 `weight: 0`（`c.ignore`／`c.filter`／`c.use` 都可以給 `weight:`）。airbrake-ruby 對**同 weight** 的 filter 不保證先後，規則之間有先後需求時請用不同的 weight（大的先跑）。
- `:blocklist` 用的是 Airbrake `KeysBlocklist`（weight -110），**永遠最後跑**，所以其他規則看得到原值，送出前才遮罩。

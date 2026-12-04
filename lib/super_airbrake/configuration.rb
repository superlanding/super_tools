# frozen_string_literal: true

module SuperAirbrake
  # SuperAirbrake.configure 的 DSL。
  #
  # 設定值的規則：沒設 → 用 gem 的預設；明確設成 nil → 不碰 Airbrake 自己的預設。
  class Configuration
    SETTINGS = [
      :project_id, :project_key, :environment, :ignore_environments, :root_directory, :logger,
      :timeout, :app_version, :sync_revision_env, :performance_stats, :query_stats, :performance_threshold_ms
    ].freeze

    QUERY_STATS = [nil, true, false, :skip_fast].freeze

    # name:    規則名稱（Symbol，唯一）
    # kind:    :notice 或 :performance
    # factory: Rule 子類別、其他類別、或回應 call 的物件／block
    # source:  :builtin、:registered、:replaced、:custom
    Entry = Struct.new(:name, :kind, :enabled, :options, :factory, :source)

    attr_reader :entries, :after_install_hooks, :airbrake_blocks

    def initialize
      @settings = {}
      @entries = []
      @after_install_hooks = []
      @airbrake_blocks = []
      @safe = true
      @frozen = false
      @sequence = Hash.new(0)
      SuperAirbrake::BUILTIN_RULES.each do |rule_class|
        @entries << Entry.new(rule_class.rule_name, rule_class.kind, rule_class.enabled_by_default, {}, rule_class, :builtin)
      end
    end

    SETTINGS.each do |key|
      define_method("#{key}=") do |value|
        ensure_mutable!
        validate_setting!(key, value)
        @settings[key] = value
      end

      define_method(key) { setting(key) }
    end

    def set?(key)
      @settings.key?(key)
    end

    def setting(key)
      @settings.key?(key) ? @settings[key] : default_for(key)
    end

    def safe=(value)
      ensure_mutable!
      @safe = value ? true : false
    end

    def safe?
      @safe
    end

    # 逃生門：拿到 Airbrake::Config 直接設 gem 沒包到的選項（只在有憑證、呼叫 Airbrake.configure 時執行）
    def airbrake(&block)
      raise ArgumentError, "airbrake 需要 block" unless block

      ensure_mutable!
      @airbrake_blocks << block
    end

    # 啟用規則並設定參數；沒給的參數沿用規則預設。專案 register 的規則第一次 rule 時加入。
    def rule(name, **options)
      ensure_mutable!
      entry = find_entry(name) || add_registered(name)
      entry.enabled = true
      entry.options = entry.options.merge(options)
      validate_entry!(entry)
      entry
    end

    def enable(name)
      ensure_mutable!
      entry!(name).enabled = true
    end

    def disable(name)
      ensure_mutable!
      entry!(name).enabled = false
    end

    # 整條換掉（保留名稱，explain 看得到）。可以給 Rule 子類別、物件或 block。
    def replace(name, callable = nil, **options, &block)
      ensure_mutable!
      raise ArgumentError, "replace 要給 callable 或 block（只能擇一）" if callable.nil? == block.nil?

      entry = entry!(name)
      entry.factory = callable || block
      entry.options = entry.options.merge(options)
      entry.source = :replaced
      entry.enabled = true
      entry
    end

    # 宣告式忽略：例外（可多個，字串或類別）＋條件（見 Matcher::CONDITIONS），條件之間 AND、陣列內 OR。
    # block 等同 if:。name:、weight: 是規則本身的參數。
    def ignore(*exceptions, name: nil, weight: 0, **conditions, &block)
      ensure_mutable!
      if block
        raise ArgumentError, "ignore 的 block 與 if: 只能擇一" if conditions.key?(:if)

        conditions[:if] = block
      end
      matcher = Matcher.new(exceptions, conditions)
      add_custom(name || next_name(:ignore), :notice, Rules::Ignore, matcher: matcher, weight: weight)
    end

    # notice 層級的自訂 filter：notice.ignore! 或修改 notice
    def filter(name = nil, weight: 0, &block)
      raise ArgumentError, "filter 需要 block" unless block

      ensure_mutable!
      add_custom(name || next_name(:filter), :notice, block, weight: weight)
    end

    def performance_filter(name = nil, weight: 0, &block)
      raise ArgumentError, "performance_filter 需要 block" unless block

      ensure_mutable!
      add_custom(name || next_name(:performance_filter), :performance, block, weight: weight)
    end

    # 掛一個 filter 物件或類別（類別會用 options new 出來；Rule 子類別照 Rule 的方式建立）
    def use(filter, name: nil, weight: nil, kind: nil, **options)
      ensure_mutable!
      kind ||= filter.respond_to?(:kind) ? filter.kind : :notice
      raise ArgumentError, "kind 只能是 #{Rule::KINDS.inspect}" unless Rule::KINDS.include?(kind)

      options = options.merge(weight: weight) unless weight.nil?
      default_name = filter.respond_to?(:rule_name) && filter.rule_name
      add_custom(name || default_name || next_name(:use), kind, filter, options)
    end

    # 規則都掛好之後呼叫，參數是 notifier（預設 Airbrake）
    def after_install(&block)
      raise ArgumentError, "after_install 需要 block" unless block

      ensure_mutable!
      @after_install_hooks << block
    end

    def entry(name)
      find_entry(name)
    end

    def freeze!
      @frozen = true
      self
    end

    def frozen_config?
      @frozen
    end

    def rules_summary
      @entries.map do |entry|
        { name: entry.name, kind: entry.kind, enabled: entry.enabled, source: entry.source, options: describe_options(entry) }
      end
    end

    def explain
      lines = ["SuperAirbrake 規則（依註冊順序）："]
      @entries.each do |entry|
        status = entry.enabled ? "開" : "關"
        options = describe_options(entry)
        detail = options.map { |key, value| "#{key}=#{explain_value(key, value)}" }.join(", ")
        lines << format("  [%s] %-22s %-11s %-9s %s", status, entry.name, entry.kind, entry.source, detail).rstrip
      end
      lines << "設定：performance_threshold_ms=#{performance_threshold_ms.inspect}, query_stats=#{query_stats.inspect}, " \
               "performance_stats=#{performance_stats.inspect}, ignore_environments=#{ignore_environments.inspect}, safe=#{@safe}"
      lines.join("\n")
    end

    private

    def default_for(key)
      case key
      when :environment
        ::Rails.env.to_s if defined?(::Rails) && ::Rails.respond_to?(:env)
      when :ignore_environments
        %w[development test]
      when :root_directory
        ::Rails.root if defined?(::Rails) && ::Rails.respond_to?(:root)
      when :logger
        default_logger
      when :app_version
        ENV["APP_REVISION"].presence
      when :sync_revision_env
        true
      when :performance_threshold_ms
        1500
      end
    end

    def default_logger
      if defined?(::Airbrake::Rails) && ::Airbrake::Rails.respond_to?(:logger) && defined?(::Rails) && ::Rails.respond_to?(:root) && ::Rails.root
        ::Airbrake::Rails.logger
      elsif defined?(::Rails) && ::Rails.respond_to?(:logger) && ::Rails.logger
        ::Rails.logger
      end
    end

    def validate_setting!(key, value)
      case key
      when :query_stats
        raise ArgumentError, "query_stats 只能是 #{QUERY_STATS.inspect}" unless QUERY_STATS.include?(value)
      when :performance_threshold_ms
        raise ArgumentError, "performance_threshold_ms 要是數字" unless value.nil? || value.is_a?(Numeric)
      end
    end

    def ensure_mutable!
      raise ConfigurationFrozen, "SuperAirbrake 已經安裝完成，設定不能再改" if @frozen
    end

    def find_entry(name)
      @entries.find { |entry| entry.name == name.to_sym }
    end

    def entry!(name)
      find_entry(name) || raise(UnknownRule, "沒有名為 #{name} 的規則（已知：#{@entries.map(&:name).join(', ')}）")
    end

    def add_registered(name)
      rule_class = Rule.lookup(name)
      raise UnknownRule, "沒有名為 #{name} 的規則，自訂規則要先 SuperAirbrake.register" unless rule_class

      entry = Entry.new(rule_class.rule_name, rule_class.kind, true, {}, rule_class, :registered)
      @entries << entry
      entry
    end

    def add_custom(name, kind, factory, options)
      name = name.to_sym
      raise ArgumentError, "規則名稱 #{name} 重複" if find_entry(name)

      entry = Entry.new(name, kind, true, options, factory, :custom)
      validate_entry!(entry)
      @entries << entry
      entry
    end

    # Rule 子類別在設定當下就檢查參數，打錯字不用等到上線才發現
    def validate_entry!(entry)
      factory = entry.factory
      factory.new(entry.options, self) if factory.is_a?(Class) && factory <= Rule
    end

    def next_name(prefix)
      @sequence[prefix] += 1
      :"#{prefix}_#{@sequence[prefix]}"
    end

    def explain_value(key, value)
      return value if key == :matcher
      return "<proc>" if value.respond_to?(:call)

      value.inspect
    end

    def describe_options(entry)
      entry.options.each_with_object({}) do |(key, value), result|
        result[key] = value.is_a?(Matcher) ? value.describe : value
      end
    end
  end
end

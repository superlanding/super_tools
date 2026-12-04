# frozen_string_literal: true

module SuperAirbrake
  # 把 Configuration 套到 Airbrake：
  # 1. 有憑證才 Airbrake.configure
  # 2. 套 query_stats（不論有沒有憑證）
  # 3. 依順序掛規則（沒有憑證也掛，Airbrake 沒設定時不會送出任何東西）
  # 4. after_install hooks
  # 5. 凍結設定
  class Installer
    attr_reader :config, :notifier, :airbrake_config, :installed

    def initialize(config, notifier:, airbrake_config:)
      @config = config
      @notifier = notifier
      @airbrake_config = airbrake_config
      @installed = []
    end

    def install
      configure_airbrake if credentials?
      apply_query_stats
      install_rules
      config.after_install_hooks.each { |hook| hook.call(notifier) }
      config.freeze!
      self
    end

    def credentials?
      config.project_id.to_s.strip != "" && config.project_key.to_s.strip != ""
    end

    def logger
      config.logger
    end

    # referer_blocklist 沿用 blocklist 的 keys（就算 blocklist 被停用或取代也一樣）
    def blocklist_patterns
      @blocklist_patterns ||= begin
        entry = config.entry(:blocklist)
        Rules::Blocklist.new(entry ? entry.options : {}, config).patterns
      end
    end

    private

    def configure_airbrake
      notifier.configure do |c|
        c.project_id = config.project_id
        c.project_key = config.project_key
        [:environment, :ignore_environments, :root_directory, :logger, :timeout, :app_version, :performance_stats].each do |key|
          value = config.setting(key)
          c.public_send("#{key}=", value) unless value.nil?
        end
        config.airbrake_blocks.each { |block| block.call(c) }
      end

      # `rake airbrake:deploy` 只讀 ENV["REVISION"]；Kamal 容器內沒有 .git
      ENV["REVISION"] ||= config.app_version.to_s if config.sync_revision_env && config.app_version.present?
    end

    def apply_query_stats
      case config.query_stats
      when true, false
        airbrake_config.query_stats = config.query_stats
      when :skip_fast
        SkipFastQuery.install!(config.performance_threshold_ms)
      end
    end

    def install_rules
      config.entries.each do |entry|
        next unless entry.enabled

        filter = build(entry)
        next if filter.nil?

        wrapped = SafeFilter.new(entry.name, filter, logger: logger, weight: weight_for(entry, filter), safe: config.safe?)
        if entry.kind == :performance
          notifier.add_performance_filter(wrapped)
        else
          notifier.add_filter(wrapped)
        end
        @installed << wrapped
      end
    end

    def build(entry)
      factory = entry.factory
      if factory.is_a?(Class) && factory <= Rule
        factory.new(entry.options, config).build(self)
      elsif factory.is_a?(Class)
        options = entry.options.reject { |key, _| key == :weight }
        options.empty? ? factory.new : factory.new(**options)
      elsif factory.respond_to?(:call)
        factory
      else
        raise ArgumentError, "規則 #{entry.name} 不是 Rule、類別或 callable"
      end
    end

    def weight_for(entry, filter)
      return entry.options[:weight] if entry.options.key?(:weight) && !entry.options[:weight].nil?

      filter.respond_to?(:weight) ? filter.weight : 0
    end
  end
end

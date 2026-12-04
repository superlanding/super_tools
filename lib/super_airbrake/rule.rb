# frozen_string_literal: true

module SuperAirbrake
  # 規則基底類別。內建規則與專案自訂規則都繼承它：
  #
  #   class NoisyHost < SuperAirbrake::Rule
  #     rule_name :noisy_host
  #     defaults hosts: []
  #
  #     def call(notice)
  #       request = notice.stash[:rack_request]
  #       notice.ignore! if request && options[:hosts].include?(request.host)
  #     end
  #   end
  #   SuperAirbrake.register(NoisyHost)
  class Rule
    KINDS = [:notice, :performance].freeze

    class << self
      def rule_name(name = nil)
        @rule_name = name.to_sym if name
        defined?(@rule_name) ? @rule_name : nil
      end

      def defaults(hash = nil)
        @defaults = hash.freeze if hash
        (defined?(@defaults) && @defaults) || {}
      end

      # :notice（錯誤通報）或 :performance（效能事件）
      def kind(value = nil)
        if value
          raise ArgumentError, "kind 只能是 #{KINDS.inspect}" unless KINDS.include?(value)

          @kind = value
        end
        (defined?(@kind) && @kind) || :notice
      end

      def enabled_by_default(value = nil)
        @enabled_by_default = value unless value.nil?
        defined?(@enabled_by_default) && @enabled_by_default ? true : false
      end

      def required_options(*keys)
        @required_options = keys unless keys.empty?
        (defined?(@required_options) && @required_options) || []
      end

      def registry
        return Rule.instance_variable_get(:@registry) if Rule.instance_variable_defined?(:@registry)

        Rule.instance_variable_set(:@registry, {})
      end

      def register(rule_class)
        name = rule_class.respond_to?(:rule_name) && rule_class.rule_name
        raise ArgumentError, "#{rule_class} 沒有設定 rule_name" unless name

        registry[name] = rule_class
      end

      def lookup(name)
        registry[name.to_sym]
      end
    end

    attr_reader :options, :config

    def initialize(options = {}, config = nil)
      @options = self.class.defaults.merge(options || {})
      @config = config
      validate!
    end

    def name
      self.class.rule_name
    end

    def weight
      @options.fetch(:weight, 0)
    end

    # 回傳要掛到 Airbrake 的 filter（預設就是自己）；回傳 nil 代表這個環境不用掛
    def build(_installer)
      self
    end

    def call(_target)
      raise NotImplementedError, "#{self.class} 要實作 call"
    end

    private

    def validate!
      missing = self.class.required_options.select { |key| @options[key].nil? }
      return if missing.empty?

      raise ArgumentError, "規則 #{name} 缺少參數：#{missing.join(', ')}"
    end

    def ancestor_named?(object, name)
      object.class.ancestors.any? { |ancestor| ancestor.name == name.to_s }
    end
  end
end

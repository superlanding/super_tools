# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # 遮掉 params／session／headers／context.url 裡的敏感 key。
    #
    # source:
    #   :rails_filter_parameters（預設）用 Rails 的 filter_parameters，延後到第一次通報才讀
    #     （initializer 比 filter_parameter_logging.rb 早載入，當下還不完整）
    #   :static 只用 keys
    # keys:          額外的 key。Regexp 原樣；String／Symbol 轉成不分大小寫的部分比對
    #                （Airbrake 對 Symbol／String 是完全相等，:passw 擋不到 password）
    # authorization: 補上 /authorization/i（filter_parameters 沒涵蓋 Authorization header）
    class Blocklist < Rule
      SOURCES = [:rails_filter_parameters, :static].freeze

      rule_name :blocklist
      enabled_by_default true
      defaults source: :rails_filter_parameters, keys: [], authorization: true, filter_parameters: nil

      def self.normalize(patterns)
        patterns.map { |pattern| pattern.is_a?(Regexp) ? pattern : /#{Regexp.escape(pattern.to_s)}/i }
      end

      def patterns
        base = options[:source] == :static ? [] : rails_filter_parameters
        list = self.class.normalize(base + Array(options[:keys]))
        list << /authorization/i if options[:authorization]
        list.uniq
      end

      # KeysBlocklist 的 weight 是 -110：不論何時註冊都最後跑，其他規則看得到原值
      def build(_installer)
        rule = self
        ::Airbrake::Filters::KeysBlocklist.new([-> { rule.patterns }])
      end

      private

      def validate!
        super
        return if SOURCES.include?(options[:source])

        raise ArgumentError, "blocklist 的 source 只能是 #{SOURCES.inspect}"
      end

      def rails_filter_parameters
        custom = options[:filter_parameters]
        return Array(custom.call) if custom.respond_to?(:call)
        return Array(custom) if custom
        return [] unless defined?(::Rails) && ::Rails.respond_to?(:application) && ::Rails.application

        Array(::Rails.application.config.filter_parameters)
      end
    end
  end
end

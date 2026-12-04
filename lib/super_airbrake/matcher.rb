# frozen_string_literal: true

module SuperAirbrake
  # c.ignore 的條件比對。
  # - 不同條件之間是 AND；同一條件給陣列是 OR。
  # - 例外與 controller 可以給字串，比對的是類別與祖先的名稱，不會觸發 autoload
  #   （initializer 比 eager_load 早跑，這時 Admin::BaseController 可能還沒載入）。
  class Matcher
    CONDITIONS = [:status, :web, :controller, :controller_path, :path, :host, :message, :job, :if, :unless].freeze

    attr_reader :exceptions, :conditions

    def initialize(exceptions = [], conditions = {})
      unknown = conditions.keys - CONDITIONS
      raise ArgumentError, "ignore 不認得的條件：#{unknown.join(', ')}（可用：#{CONDITIONS.join(', ')}）" unless unknown.empty?

      @exceptions = Array(exceptions).flatten
      @conditions = conditions
    end

    def match?(notice)
      exception = notice.stash[:exception]
      return false unless exception_match?(exception)

      CONDITIONS.each do |key|
        next if key == :unless || !@conditions.key?(key)
        return false unless condition_match?(key, @conditions[key], notice, exception)
      end

      return false if @conditions.key?(:unless) && @conditions[:unless].call(notice)

      true
    end

    def describe
      parts = []
      parts << @exceptions.map { |e| e.is_a?(Module) ? e.name : e.to_s }.join(" | ") unless @exceptions.empty?
      @conditions.each do |key, value|
        parts << "#{key}=#{value.respond_to?(:call) ? '<proc>' : value.inspect}"
      end
      parts.empty? ? "(全部)" : parts.join(" ")
    end

    class << self
      # Rails 對這個例外回的 HTTP status（依 rescue_responses，含專案自己加的對應）；沒有 ActionDispatch 時回 nil
      def status_for(exception)
        return nil unless exception && defined?(::ActionDispatch::ExceptionWrapper)

        ::ActionDispatch::ExceptionWrapper.status_code_for_exception(exception.class.name)
      end

      def rack_request(notice)
        notice.stash[:rack_request]
      end

      def controller(notice)
        request = rack_request(notice)
        return nil unless request && request.respond_to?(:env)

        request.env["action_controller.instance"]
      end

      # Sidekiq 的 notice 在 params[:job]（"wrapped" 是 ActiveJob 包裝前的類別），ActiveJob 的在 params[:job_class]
      def job_name(notice)
        params = notice[:params] || {}
        job = params[:job] || params["job"]
        if job.is_a?(Hash)
          (job["wrapped"] || job[:wrapped] || job["class"] || job[:class]).to_s.presence
        else
          (params[:job_class] || params["job_class"]).to_s.presence
        end
      end

      def kind_of_name?(object, expected)
        return object.is_a?(expected) if expected.is_a?(Module)

        object.class.ancestors.any? { |ancestor| ancestor.name == expected.to_s }
      end
    end

    private

    def exception_match?(exception)
      return true if @exceptions.empty?
      return false unless exception

      @exceptions.any? { |expected| self.class.kind_of_name?(exception, expected) }
    end

    def condition_match?(key, expected, notice, exception)
      case key
      when :status
        Array(expected).include?(self.class.status_for(exception))
      when :web
        (!self.class.rack_request(notice).nil?) == (expected ? true : false)
      when :controller
        controller = self.class.controller(notice)
        controller ? Array(expected).any? { |e| self.class.kind_of_name?(controller, e) } : false
      when :controller_path
        controller = self.class.controller(notice)
        return false unless controller && controller.respond_to?(:controller_path)

        any_value?(expected, controller.controller_path.to_s, :prefix)
      when :path
        request = self.class.rack_request(notice)
        request && request.respond_to?(:path) ? any_value?(expected, request.path.to_s, :prefix) : false
      when :host
        request = self.class.rack_request(notice)
        request && request.respond_to?(:host) ? any_value?(expected, request.host.to_s, :exact) : false
      when :message
        exception ? any_value?(expected, exception.message.to_s, :include) : false
      when :job
        name = self.class.job_name(notice)
        name ? any_value?(Array(expected).map { |e| e.is_a?(Module) ? e.name : e }, name, :exact) : false
      when :if
        expected.call(notice) ? true : false
      end
    end

    def any_value?(expected, actual, string_mode)
      Array(expected).any? do |value|
        if value.is_a?(Regexp)
          value.match?(actual)
        else
          case string_mode
          when :prefix then actual.start_with?(value.to_s)
          when :include then actual.include?(value.to_s)
          else actual == value.to_s
          end
        end
      end
    end
  end
end

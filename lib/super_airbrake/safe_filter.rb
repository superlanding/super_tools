# frozen_string_literal: true

module SuperAirbrake
  # 包住每一條規則：保留 weight 讓 Airbrake 排序，safe 時規則出錯只寫 log、不影響通報與 request。
  class SafeFilter
    attr_reader :name, :filter, :weight

    def initialize(name, filter, logger:, weight:, safe:)
      @name = name
      @filter = filter
      @logger = logger
      @weight = weight
      @safe = safe
    end

    def call(target)
      @filter.call(target)
    rescue StandardError => e
      raise unless @safe

      @logger.error("[SuperAirbrake] 規則 #{@name} 出錯：#{e.class}: #{e.message}") if @logger
      nil
    end
  end
end

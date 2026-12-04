# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # KeysBlocklist 只遮 context.url；這條把 context[:referer] 與 headers 裡 HTTP_REFERER 的 query 也遮掉
    # （例如重設密碼頁的 reset_password_token）。keys 沿用 blocklist 規則的設定。
    class RefererBlocklist < Rule
      rule_name :referer_blocklist
      enabled_by_default true

      class Filter < ::Airbrake::Filters::KeysBlocklist
        def initialize(patterns_source)
          super([])
          @patterns_source = patterns_source
          @patterns_loaded = false
        end

        def call(notice)
          load_patterns!
          context = notice[:context]
          context[:referer] = filter_referer(context[:referer]) if context[:referer]

          headers = context[:headers]
          return unless headers.is_a?(Hash) && headers["HTTP_REFERER"]

          context[:headers] = headers.merge("HTTP_REFERER" => filter_referer(headers["HTTP_REFERER"]))
        end

        private

        def load_patterns!
          return if @patterns_loaded

          @patterns = @patterns_source.call
          @patterns_loaded = true
        end

        def filter_referer(referer)
          url = URI(referer)
          url.query ? filter_url_params(url) : referer
        rescue URI::InvalidURIError
          referer
        end
      end

      def build(installer)
        Filter.new(-> { installer.blocklist_patterns })
      end
    end
  end
end

# frozen_string_literal: true

module SuperAirbrake
  module Rules
    # c.ignore 產生的規則：條件都符合就 notice.ignore!
    class Ignore < Rule
      rule_name :ignore
      enabled_by_default true
      required_options :matcher

      def call(notice)
        notice.ignore! if options[:matcher].match?(notice)
      end
    end
  end
end

# frozen_string_literal: true

module Rain
  module CLI
    # Loads the dead man's switch only when one of its commands runs and stops with its message when it can't go on.
    module Switch
      DEFAULTS = { period: '1mo', path: nil, host: 'raindeer', iterations_per_second: nil }.freeze
      HOSTS = %w[raindeer cloudflare].freeze

      class << self
        def fill(iterations_per_second:, **)
          run_switch { Rain::Switch::Filler.fill(timing: switch_timing(iterations_per_second), **) }
        end

        # A site on Cloudflare Pages gets a Pages Function as its gate in place of the Raindeer server.
        def build(application_path:, host:, iterations_per_second:, **)
          run_switch do
            raise Rain::Switch::SwitchError, "Expected host raindeer or cloudflare, got #{host.inspect}" unless HOSTS.include?(host)

            Rain::Switch::Builder.build(application_path:, timing: switch_timing(iterations_per_second), **)
            Rain::Switch::Gate.write_cloudflare_function(application_path:) if host == 'cloudflare'
          end
        end

        def solve(**)
          run_switch { Rain::Switch::Solver.solve(**) }
        end

        def speed
          run_switch { puts "#{Rain::Switch::Chain.speed} iterations a second on one core of this computer" }
        end

        private

        # The fastest core's speed from the config so the switch stays calibrated as computers get faster.
        def switch_timing(iterations_per_second)
          return Rain::Switch::TIMING unless iterations_per_second

          iterations = Integer(iterations_per_second.to_s, 10, exception: false)
          unless iterations&.positive?
            raise Rain::Switch::SwitchError, "Expected a whole number for iterations_per_second, got #{iterations_per_second.inspect}"
          end

          Rain::Switch::TIMING.with(iterations_per_second: iterations)
        end

        def run_switch
          require_relative '../switch/switch'
          yield
        rescue Rain::Switch::SwitchError => e
          warn e.message
          exit 1
        end
      end
    end
  end
end

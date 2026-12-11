# frozen_string_literal: true

module Rain
  module CLI
    # Loads the dead man's switch only when one of its commands runs and stops with its message when it can't go on.
    module Switch
      DEFAULTS = { period: '1mo', path: nil, host: 'raindeer' }.freeze
      HOSTS = %w[raindeer cloudflare].freeze

      class << self
        def fill(**)
          run_switch { Rain::Switch::Filler.fill(**) }
        end

        # A site on Cloudflare Pages gets a Pages Function as its gate in place of the Raindeer server.
        def build(application_path:, host:, **)
          run_switch do
            raise Rain::Switch::SwitchError, "Expected host raindeer or cloudflare, got #{host.inspect}" unless HOSTS.include?(host)

            Rain::Switch::Builder.build(application_path:, **)
            Rain::Switch::Gate.write_cloudflare_function(application_path:) if host == 'cloudflare'
          end
        end

        def solve(**)
          run_switch { Rain::Switch::Solver.solve(**) }
        end

        private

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

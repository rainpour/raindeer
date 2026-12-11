# frozen_string_literal: true

require 'openssl'
require_relative 'chain'
require_relative 'gate'
require_relative 'pool_puzzle'
require_relative 'filler'
require_relative 'builder'
require_relative 'solver'

module Rain
  # A dead man's switch for static sites. Secrets are encrypted at the end of a chain of files that each take a fast
  # computer one step of PBKDF2 to find the next. Building the site again replaces the chain so nobody can finish an
  # old one.
  module Switch
    class SwitchError < StandardError; end

    # How many PBKDF2 iterations a second the fastest single core runs and how long each step takes it.
    Timing = Data.define(:iterations_per_second, :step_seconds) do
      def step_length
        iterations_per_second * step_seconds
      end

      def step_count(period_seconds)
        (period_seconds.to_f / step_seconds).ceil
      end
    end

    # Estimated for an Apple M-series performance core with 10 minute steps so a month is 4,320 files.
    TIMING = Timing.new(iterations_per_second: 10_000_000, step_seconds: 600)
    PERIOD_UNITS = { 's' => 1, 'h' => 3_600, 'd' => 86_400, 'w' => 604_800, 'mo' => 2_592_000 }.freeze

    class << self
      # The seconds in a period like "1mo", "2w", "10d" or "12h". A month is 30 days.
      def period_seconds(period)
        match = period.to_s.strip.match(/\A(\d+)\s*(mo|w|d|h|s)\z/)
        raise SwitchError, "Expected a period like 1mo, 2w, 10d or 12h, got #{period.inspect}" unless match

        Integer(match[1], 10) * PERIOD_UNITS.fetch(match[2])
      end

      # Where puzzles wait to be used. They hold the keys to the secrets they'll lock so they stay off the repo.
      def home_path
        ENV.fetch('RAIN_SWITCH_HOME') { File.join(Dir.home, '.raindeer', 'switch') }
      end

      def pool_path
        File.join(home_path, 'pool')
      end

      # A label hash ties each derived value to its purpose so a step's end can't stand in for a key.
      def label_hash(label, bytes)
        OpenSSL::Digest.digest('SHA256', "raindeer-switch-#{label}#{bytes}")
      end

      # The file a step's end leads to.
      def step_name(step_end)
        label_hash('name', step_end)[0, 16].unpack1('H*')
      end

      def xor_bytes(first, second)
        first.bytes.zip(second.bytes).map { |a, b| a ^ b }.pack('C*')
      end
    end
  end
end

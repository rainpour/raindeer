# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'securerandom'

module Rain
  module Switch
    # A puzzle in the pool. Each step's start hashed for the step length gives its end which the build keeps secret.
    PoolPuzzle = Data.define(:path, :period_seconds, :step_length, :starts, :ends) do
      class << self
        def create(period_seconds:, step_length:, step_count:)
          name = "#{Time.now.strftime('%Y%m%d%H%M%S')}-#{SecureRandom.hex(4)}.json"
          starts = Array.new(step_count) { SecureRandom.random_bytes(32) }
          new(path: File.join(Switch.pool_path, name), period_seconds:, step_length:, starts:, ends: Array.new(step_count))
        end

        def load(path)
          data = JSON.parse(File.read(path), symbolize_names: true)
          new(path:, period_seconds: data[:period_seconds], step_length: data[:step_length],
              starts: data[:starts].map { [it].pack('H*') }, ends: data[:ends].map { it && [it].pack('H*') })
        end

        def all
          Dir[File.join(Switch.pool_path, '*.json')].sort.map { load(it) }
        end
      end

      def complete?
        ends.none?(&:nil?)
      end

      def made_for?(period_seconds:, step_length:)
        self.period_seconds == period_seconds && self.step_length == step_length
      end

      def step_count
        starts.size
      end

      # Written whole then renamed so a stop part way never leaves half a file. Only the owner can read it.
      def save
        FileUtils.mkdir_p(File.dirname(path), mode: 0o700)
        data = { period_seconds:, step_length:, starts: starts.map { it.unpack1('H*') }, ends: ends.map { it&.unpack1('H*') } }
        File.write("#{path}.tmp", JSON.generate(data), perm: 0o600)
        File.rename("#{path}.tmp", path)
      end

      def delete
        FileUtils.rm_f(path)
      end
    end
  end
end

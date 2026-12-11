# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'securerandom'

module Rain
  module Switch
    # Locks the secrets in "switch/" behind a puzzle from the pool and writes the chain of files to "public/switch/".
    # The previous chain is deleted so anyone part way through it can't go on.
    module Builder
      PAGE_PATH = File.expand_path('solver.html', __dir__)

      class << self
        def build(application_path:, period:, path: nil, timing: TIMING, output: $stdout)
          secrets = read_secrets(File.join(application_path, 'switch'))
          puzzle = next_puzzle(period:, step_length: timing.step_length)
          path = start_path(path)

          switch_path = File.join(application_path, 'public', 'switch')
          FileUtils.rm_rf(switch_path)
          write_steps(puzzle:, steps_path: File.join(switch_path, 'steps'), secrets:)
          Gate.write_table(application_path:, names: puzzle.ends.map { Switch.step_name(it) }, step_seconds: timing.step_seconds)
          write_page(puzzle:, page_path: File.join(switch_path, "#{path}.html"), iterations_per_second: timing.iterations_per_second)
          puzzle.delete

          output.puts "Locked #{secrets.size} secret(s) for #{period}. The link is /switch/#{path}.html"
          output.puts "#{PoolPuzzle.all.count(&:complete?)} puzzle(s) left in the pool."
          path
        end

        private

        def read_secrets(secrets_path)
          files = Dir.glob('**/*', base: secrets_path).select { File.file?(File.join(secrets_path, it)) }.sort
          raise SwitchError, "Put the secrets to lock in #{secrets_path}" if files.empty?

          files.map { |name| { name:, data: [File.binread(File.join(secrets_path, name))].pack('m0') } }
        end

        # The oldest finished puzzle for the period so puzzles are used in the order they were made.
        def next_puzzle(period:, step_length:)
          period_seconds = Switch.period_seconds(period)
          puzzle = PoolPuzzle.all.find { |each_puzzle| each_puzzle.complete? && each_puzzle.made_for?(period_seconds:, step_length:) }
          return puzzle if puzzle

          fill_command = "rain switch fill --period #{period}"
          if PoolPuzzle.all.any? { |each_puzzle| each_puzzle.complete? && each_puzzle.period_seconds == period_seconds }
            raise SwitchError, "The pool's #{period} puzzles were made for another iterations_per_second. Run \"#{fill_command}\" again."
          end

          raise SwitchError, "No #{period} puzzle is ready. Run \"#{fill_command}\" first."
        end

        def start_path(path)
          return SecureRandom.hex(16) if path.nil? || path.to_s.empty?
          raise SwitchError, "Use letters, numbers and dashes in the path, got #{path.inspect}" unless path.to_s.match?(/\A[a-z0-9-]+\z/i)

          path.to_s
        end

        # Each step's end names the next file and unmasks the start inside it. The last end names the secrets file.
        def write_steps(puzzle:, steps_path:, secrets:)
          FileUtils.mkdir_p(steps_path)
          puzzle.ends.each_with_index do |step_end, index|
            File.write(File.join(steps_path, "#{Switch.step_name(step_end)}.txt"), step_contents(puzzle:, index:, secrets:))
          end
        end

        def step_contents(puzzle:, index:, secrets:)
          step_end = puzzle.ends[index]
          next_start = puzzle.starts[index + 1]
          return encrypt_secrets(step_end:, secrets:) unless next_start

          Switch.xor_bytes(next_start, Switch.label_hash('next', step_end)).unpack1('H*')
        end

        # The link is one page with the start inside so any file server can serve it.
        def write_page(puzzle:, page_path:, iterations_per_second:)
          start = { start: puzzle.starts.first.unpack1('H*'), step_count: puzzle.step_count, step_length: puzzle.step_length,
                    iterations_per_second:, period_seconds: puzzle.period_seconds }
          File.write(page_path, File.read(PAGE_PATH).sub('>START<', ">#{JSON.generate(start)}<"))
        end

        def encrypt_secrets(step_end:, secrets:)
          cipher = OpenSSL::Cipher.new('aes-256-gcm').encrypt
          cipher.key = Switch.label_hash('key', step_end)
          iv = cipher.random_iv
          data = cipher.update(JSON.generate(secrets)) + cipher.final + cipher.auth_tag
          JSON.generate(iv: iv.unpack1('H*'), data: [data].pack('m0'))
        end
      end
    end
  end
end

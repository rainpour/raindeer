# frozen_string_literal: true

require 'etc'

module Rain
  module Switch
    # Fills the pool with puzzles using every core. Each finished step is saved so filling can stop and carry on.
    module Filler
      class << self
        def fill(period:, count:, timing: TIMING, workers: Etc.nprocessors, output: $stdout)
          period_seconds = Switch.period_seconds(period)
          puzzles = unfinished_puzzles(period_seconds:, step_length: timing.step_length)
          puzzles += Array.new([count - puzzles.size, 0].max) do
            PoolPuzzle.create(period_seconds:, step_length: timing.step_length, step_count: timing.step_count(period_seconds))
          end
          report_estimate(puzzles:, step_length: timing.step_length, workers:, output:)

          puzzles.each_with_index do |puzzle, index|
            output.puts "Puzzle #{index + 1} of #{puzzles.size}"
            fill_puzzle(puzzle:, workers:, output:)
          end
        end

        private

        def unfinished_puzzles(period_seconds:, step_length:)
          PoolPuzzle.all.select { |puzzle| !puzzle.complete? && puzzle.made_for?(period_seconds:, step_length:) }
        end

        def report_estimate(puzzles:, step_length:, workers:, output:)
          steps = puzzles.sum { |puzzle| puzzle.ends.count(&:nil?) }
          seconds = steps * step_length / (Chain.speed * workers)
          output.puts "Filling #{puzzles.size} puzzle(s) on #{workers} cores. About #{format_duration(seconds)} on this computer."
        end

        def fill_puzzle(puzzle:, workers:, output:)
          puzzle.save
          queue = unfinished_steps(puzzle)
          lock = Mutex.new
          record_end = lambda do |index, step_end|
            lock.synchronize do
              puzzle.ends[index] = step_end
              puzzle.save
              output.print "\r#{puzzle.ends.count { !it.nil? }} of #{puzzle.step_count} steps"
            end
          end

          Array.new([workers, queue.size].min) { Thread.new { hash_steps(puzzle:, queue:, record_end:) } }.each(&:join)
          output.puts
        end

        def unfinished_steps(puzzle)
          Queue.new.tap do |queue|
            puzzle.ends.each_index { |index| queue << index if puzzle.ends[index].nil? }
            queue.close
          end
        end

        # One core's helper takes steps off the queue until none are left.
        def hash_steps(puzzle:, queue:, record_end:)
          Chain.open_chain(puzzle.step_length) do |hash_chain|
            while (index = queue.pop)
              record_end.call(index, hash_chain.call(puzzle.starts[index]))
            end
          end
        end

        def format_duration(seconds)
          return "#{(seconds / 86_400.0).round(1)} days" if seconds >= 86_400
          return "#{(seconds / 3_600.0).round(1)} hours" if seconds >= 3_600

          return "#{(seconds / 60.0).ceil} minutes" if seconds >= 60

          'under a minute'
        end
      end
    end
  end
end

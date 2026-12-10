# frozen_string_literal: true

require 'digest'
require 'json'
require 'lowdata'

module Rain
  module Pipelines
    class << self
      # The table pipelines wait in. An app with a queue table of its own sets another like "Rain::Pipelines.table = :jobs"
      # before its migration and its app boot.
      attr_writer :table

      def table = @table || :queue
    end

    # Makes the table pipelines wait in from an app's migration like "up { Rain::Pipelines.create_table(self) }".
    def self.create_table(database)
      database.create_table(table) do
        primary_key :id
        String :pipeline, null: false
        String :steps, null: false
        String :data, text: true, null: false
        String :unique_key, unique: true
        Integer :attempts, null: false, default: 0
        DateTime :run_at, null: false
        DateTime :locked_at
        DateTime :finished_at
        DateTime :failed_at
        String :error, text: true
        DateTime :created_at, null: false
        index %i[finished_at failed_at run_at]
      end
    end

    # Pipelines waiting to run. One is claimed by setting locked_at so no transaction stays open while it runs. A process
    # that dies while running one leaves its lock to expire and it runs again.
    module PipelineQueue
      QueuedPipeline = Data.define(:id, :pipeline, :steps, :data, :attempts)

      LOCK_SECONDS = 600
      MAX_ATTEMPTS = 10
      KEPT_SECONDS = 86_400

      class << self
        # One keyed by an interval's turn is only queued once however many processes ticked that turn.
        def enqueue(pipeline:, steps:, data:, unique_key: nil, now: Time.now)
          row = { pipeline:, steps: JSON.generate(steps), data: JSON.generate(data), unique_key:, attempts: 0, run_at: now,
                  created_at: now }
          rows.insert_conflict(target: :unique_key).insert(row)
        end

        # The next one due with its attempts counted or nil. Its attempts must be unchanged so two processes that read the
        # same row can't both claim it. Where the database can skip locked rows others don't wait on this one.
        def claim(now: Time.now)
          database.transaction do
            row = unclaimed(due(now).order(:run_at, :id)).first
            queued_from(row) if row && lock_row(row, now)
          end
        end

        def finish(queued, now: Time.now)
          rows.where(id: queued.id).update(finished_at: now, locked_at: nil, error: nil)
        end

        # Runs again later from its first step or stops for good after MAX_ATTEMPTS.
        def fail_attempt(queued, error:, now: Time.now)
          return rows.where(id: queued.id).update(failed_at: now, locked_at: nil, error:) if queued.attempts >= MAX_ATTEMPTS

          rows.where(id: queued.id).update(run_at: now + retry_seconds(queued.attempts), locked_at: nil, error:)
        end

        # Finished ones are kept a day so an interval's turn can't queue its pipeline again.
        def prune(now: Time.now)
          rows.where { finished_at < now - KEPT_SECONDS }.delete
        end

        # 15 seconds then doubling up to an hour.
        def retry_seconds(attempts) = [15 * (2**(attempts - 1)), 3600].min

        # The key for one queued during an interval's tick so each turn queues it once.
        def turn_key(pipeline:, steps:, data:, interval:)
          turn = interval.triggered_at.to_i / interval.seconds
          Digest::SHA256.hexdigest(JSON.generate([pipeline, steps, data, interval.seconds, turn]))
        end

        private

        # Rows another process is claiming are skipped rather than waited on where the database can.
        def unclaimed(due)
          return due unless due.supports_skip_locked?

          due.for_update.skip_locked
        end

        def lock_row(row, now)
          rows.where(id: row[:id], attempts: row[:attempts]).update(locked_at: now, attempts: row[:attempts] + 1) == 1
        end

        def queued_from(row)
          QueuedPipeline.new(id: row[:id], pipeline: row[:pipeline], steps: JSON.parse(row[:steps]).map(&:to_sym),
                             data: JSON.parse(row[:data], symbolize_names: true), attempts: row[:attempts] + 1)
        end

        def due(now)
          stale = now - LOCK_SECONDS
          rows.where(finished_at: nil, failed_at: nil).where { run_at <= now }
              .where(Sequel.|({ locked_at: nil }, Sequel[:locked_at] < stale))
        end

        def rows = database[Pipelines.table]

        def database
          LowData.database || raise(LowData::ConfigError, LowData::ConfigError::MISSING_DATABASE)
        end
      end
    end
  end
end

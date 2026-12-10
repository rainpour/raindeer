# frozen_string_literal: true

require 'lowdata'
require_relative '../../../lib/pipelines/pipeline'

class OrderPipeline < Rain::Pipelines::Pipeline
  def self.ran = @ran ||= []

  def check_stock
    self.class.ran << :check_stock
    3
  end

  def remit(event: PipelineEvent)
    self.class.ran << :remit
    raise 'Declined' if event.data[:order_id] == 13

    event.value * event.data[:order_id]
  end
end

RSpec.describe Rain::Pipelines::Pipeline do
  let(:queue) { LowData.database[:queue] }
  let(:worker) { Rain::Pipelines::PipelineWorker }

  before do
    LowData.database = Sequel.sqlite.tap { Rain::Pipelines.create_table(it) }
    OrderPipeline.ran.clear
  end

  after { LowData.database = nil }

  it 'queues its steps and runs nothing until a worker claims them' do
    OrderPipeline[:check_stock, :remit, order_id: 7]
    expect([queue.count, OrderPipeline.ran]).to eq([1, []])
  end

  it 'runs each step with what the one before returned' do
    expect(OrderPipeline.run(steps: %i[check_stock remit], data: { order_id: 7 })).to eq(21)
  end

  it 'runs a claimed pipeline once and marks it finished' do
    OrderPipeline[:check_stock, :remit, order_id: 7]
    expect(worker.run_due(until_time: Float::INFINITY)).to eq(1)
    expect([worker.run_due(until_time: Float::INFINITY), OrderPipeline.ran]).to eq([0, %i[check_stock remit]])
    expect(queue.first).to include(attempts: 1, error: nil, finished_at: be_a(Time))
  end

  it 'runs a failed pipeline again from its first step later' do
    OrderPipeline[:check_stock, :remit, order_id: 13]
    worker.run_due(until_time: Float::INFINITY)
    row = queue.first
    expect([row[:error], row[:finished_at], row[:run_at] > Time.now + 10]).to eq(['RuntimeError: Declined', nil, true])
  end

  it 'stops for good after its last attempt' do
    OrderPipeline[:check_stock, :remit, order_id: 13]
    queue.update(attempts: Rain::Pipelines::PipelineQueue::MAX_ATTEMPTS - 1)
    worker.run_due(until_time: Float::INFINITY)
    expect(queue.first[:failed_at]).to be_a(Time)
  end

  it 'claims a pipeline again once a process that died holding it has let its lock expire' do
    OrderPipeline[:check_stock, :remit, order_id: 7]
    queue.update(locked_at: Time.now - Rain::Pipelines::PipelineQueue::LOCK_SECONDS - 1)
    expect(worker.run_due(until_time: Float::INFINITY)).to eq(1)
  end

  it 'refuses steps the pipeline does not have and data that is not JSON' do
    expect { OrderPipeline[:ship] }.to raise_error(ArgumentError, 'OrderPipeline has no step :ship')
    expect { OrderPipeline[:instance_variable_set] }.to raise_error(ArgumentError, /no step :instance_variable_set/)
    expect { OrderPipeline[:remit, at: Float::NAN] }.to raise_error(JSON::GeneratorError)
  end

  it 'queues once per interval turn however many processes tick it' do
    interval = Low::Loop::Interval[every_minute: 1]
    interval.instance_variable_set(:@triggered_at, Time.at(600))
    allow(Providers['low.event.pool']).to receive(:event_tree_now).and_return(Struct.new(:root_event).new(interval))
    3.times { OrderPipeline[:check_stock, order_id: 7] }
    expect(queue.count).to eq(1)
  end

  it 'queues itself when an interval it observes ticks' do
    schedule = Class.new(described_class) do
      def self.name = 'SchedulePipeline'
      def self.tick = self[:report]
      def report = nil
    end
    schedule.observe Low::Loop::Interval[every_hour: 5]
    Low::Loop::Interval[every_hour: 5].tick
    expect(queue.select_map(%i[pipeline unique_key])).to match([['SchedulePipeline', a_string_matching(/\A\h{64}\z/)]])
  end

  it 'uses the table an app names' do
    Rain::Pipelines.table = :pipeline_queue
    LowData.database = Sequel.sqlite.tap { Rain::Pipelines.create_table(it) }
    OrderPipeline[:check_stock]
    expect([LowData.database[:pipeline_queue].count, LowData.database.table_exists?(:queue)]).to eq([1, false])
  ensure
    Rain::Pipelines.table = nil
  end

  it 'only runs pipelines a queued row may name' do
    expect { Rain::Pipelines.pipeline_named('File') }.to raise_error(ArgumentError, '"File" isn\'t a pipeline')
  end
end

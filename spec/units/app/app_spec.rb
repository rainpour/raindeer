# frozen_string_literal: true

require_relative '../../../lib/app/app'

RSpec.describe Rain::App do
  around do |example|
    described_class.watching = true
    example.run
  ensure
    described_class.watching = nil
  end

  it 'reloads once the requests under way are done' do
    order = Queue.new
    serving = Thread::Queue.new
    request = Thread.new { described_class.serving { serving << true and sleep(0.1) and order << :request } }
    serving.pop

    described_class.reloading { order << :reload }
    request.join

    expect([order.pop, order.pop]).to eq(%i[request reload])
  end

  it 'holds new requests back until a reload is done' do
    order = Queue.new
    reloading = Thread::Queue.new
    reload = Thread.new { described_class.reloading { reloading << true and sleep(0.1) and order << :reload } }
    reloading.pop

    described_class.serving { order << :request }
    reload.join

    expect([order.pop, order.pop]).to eq(%i[reload request])
  end

  it 'serves straight away when it is not watching' do
    described_class.watching = nil

    expect(described_class.serving { :served }).to eq(:served)
  end
end

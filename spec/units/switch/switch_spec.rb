# frozen_string_literal: true

require 'tmpdir'
require_relative '../../../lib/switch/switch'

RSpec.describe Rain::Switch do
  let(:home_path) { Dir.mktmpdir }
  let(:application_path) { Dir.mktmpdir }
  let(:output) { StringIO.new }
  # Tiny steps so a whole switch builds and solves in moments.
  let(:timing) { Rain::Switch::Timing.new(iterations_per_second: 1_000, step_seconds: 2) }

  around do |example|
    ENV['RAIN_SWITCH_HOME'] = home_path
    example.run
  ensure
    ENV.delete('RAIN_SWITCH_HOME')
    FileUtils.rm_rf([home_path, application_path])
  end

  def write_secret(name, contents)
    path = File.join(application_path, 'switch', name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, contents)
  end

  def fill_pool(period: '10s', count: 1)
    Rain::Switch::Filler.fill(period:, count:, workers: 2, output:, timing:)
  end

  def build_switch(period: '10s', path: 'for-alex')
    Rain::Switch::Builder.build(application_path:, period:, path:, output:, timing:)
  end

  describe '.period_seconds' do
    it 'reads months weeks days and hours' do
      expect(%w[1mo 2w 10d 12h].map { described_class.period_seconds(it) }).to eq([2_592_000, 1_209_600, 864_000, 43_200])
    end

    it 'refuses a period without a unit' do
      expect { described_class.period_seconds('30') }.to raise_error(Rain::Switch::SwitchError, /Expected a period/)
    end
  end

  describe Rain::Switch::Chain do
    it 'runs a start through PBKDF2 in chunks the same as OpenSSL' do
      start = SecureRandom.random_bytes(32)
      expected = [1_000_000, 3].reduce(start) do |hash, iterations|
        OpenSSL::KDF.pbkdf2_hmac(hash, salt: 'raindeer-switch-step', iterations:, length: 32, hash: 'sha256')
      end

      expect(described_class.open_chain(1_000_003) { |hash_chain| hash_chain.call(start) }).to eq(expected)
    end
  end

  describe Rain::Switch::Filler do
    it 'fills a puzzle with one step for each step of the period' do
      fill_pool

      puzzle = Rain::Switch::PoolPuzzle.all.first
      expect([puzzle.complete?, puzzle.step_count, File.stat(puzzle.path).mode & 0o777]).to eq([true, 5, 0o600])
    end

    it 'carries on an unfinished puzzle rather than starting another' do
      puzzle = Rain::Switch::PoolPuzzle.create(period_seconds: 10, step_length: 2_000, step_count: 5)
      puzzle.ends[0] = 'x' * 32
      puzzle.save

      fill_pool

      expect([Rain::Switch::PoolPuzzle.all.size, Rain::Switch::PoolPuzzle.all.first.ends[0]]).to eq([1, 'x' * 32])
    end
  end

  describe Rain::Switch::Builder do
    before do
      write_secret('letter.md', 'Dear Alex')
      write_secret('keys/backup.txt', 'abc123')
    end

    it 'writes a start page and one file for each step then uses up the puzzle' do
      fill_pool
      build_switch

      switch_path = File.join(application_path, 'public', 'switch')
      expect(Dir.children(switch_path).sort).to eq(%w[for-alex.html steps])
      expect(Dir.children(File.join(switch_path, 'steps')).size).to eq(5)
      expect(Rain::Switch::PoolPuzzle.all).to be_empty
    end

    it 'only uses a puzzle made for the period' do
      fill_pool(period: '10s')

      expect { build_switch(period: '20s') }.to raise_error(Rain::Switch::SwitchError, /No 20s puzzle is ready/)
    end

    it 'says when the pool was made for another speed' do
      fill_pool

      faster = timing.with(iterations_per_second: 2_000)
      expect { Rain::Switch::Builder.build(application_path:, period: '10s', output:, timing: faster) }
        .to raise_error(Rain::Switch::SwitchError, /made for another iterations_per_second/)
    end

    it 'keeps no secret in plain text' do
      fill_pool
      build_switch

      contents = Dir[File.join(application_path, 'public', 'switch', '**', '*')].select { File.file?(it) }.map { File.read(it) }
      expect(contents.join).not_to include('Dear Alex')
    end
  end

  describe Rain::Switch::Gate do
    let(:table_path) { File.join(application_path, 'config', 'switch-gate.json') }

    before do
      write_secret('letter.md', 'Dear Alex')
      fill_pool
      build_switch
    end

    def request_step(name)
      request = Protocol::HTTP::Request.new('http', nil, 'GET', "/switch/steps/#{name}.txt")
      Dir.chdir(application_path) { described_class.request(event: Struct.new(:request).new(request)) }
    end

    it 'opens each step one step of time after the last' do
      opens_at = JSON.parse(File.read(table_path)).values

      expect(opens_at.each_cons(2).map { |first, second| second - first }).to eq([2, 2, 2, 2])
    end

    it 'turns away a step before it opens and says how long to wait' do
      response = request_step(JSON.parse(File.read(table_path)).keys.last).response

      expect([response.status, response.headers['retry-after'].to_i]).to eq([429, 10])
    end

    it 'lets an open step and an unknown one through to the files' do
      name = JSON.parse(File.read(table_path)).keys.first
      File.write(table_path, JSON.generate(name => Time.now.to_i - 1))

      expect([request_step(name), request_step('0' * 32)]).to eq([nil, nil])
    end

    it 'writes a Cloudflare Pages Function with the same opening times' do
      described_class.write_cloudflare_function(application_path:)

      function = File.read(File.join(application_path, 'functions', 'switch', 'steps', '[name].js'))
      expect(function).to include("const OPENS_AT = #{File.read(table_path)};")
    end
  end

  describe Rain::Switch::Solver do
    let(:link) { File.join(application_path, 'public', 'switch', 'for-alex.html') }
    let(:output_path) { File.join(application_path, 'unlocked') }

    before do
      write_secret('letter.md', 'Dear Alex')
      write_secret('keys/backup.txt', 'abc123')
      fill_pool(count: 2)
      build_switch
    end

    it 'follows the chain and unlocks every secret' do
      Rain::Switch::Solver.solve(link:, output_path:, output:)

      unlocked = Dir.glob('**/*', base: output_path).select { File.file?(File.join(output_path, it)) }
      expect(unlocked.to_h { [it, File.read(File.join(output_path, it))] }).to eq('letter.md' => 'Dear Alex', 'keys/backup.txt' => 'abc123')
    end

    it 'stops when a new build has replaced the chain' do
      old_page = File.read(link)
      build_switch
      File.write(link, old_page)

      expect { Rain::Switch::Solver.solve(link:, output_path:, output:) }.to raise_error(Rain::Switch::SwitchError, /reset/)
    end
  end
end

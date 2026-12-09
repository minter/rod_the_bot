require "test_helper"

class RodTheBot::EdgeReplayWorkerTest < ActiveSupport::TestCase
  def setup
    Sidekiq::Worker.clear_all
    @worker = RodTheBot::EdgeReplayWorker.new
    @source = mock("edge replay source")
    @worker.stubs(:source).returns(@source)
    ENV["NHL_TEAM_ID"] = "12"
    ENV["NHL_TEAM_ABBREVIATION"] = "CAR"

    # Create output directory for tests
    @output_dir = Rails.root.join("tmp", "edge_replays")
    FileUtils.mkdir_p(@output_dir)
    @created_files = []
  end

  test "perform returns early if replay already exists" do
    game_id = 2025020660
    # Tests run in parallel processes that share tmp/edge_replays, so a test that
    # creates a replay file uses an event ID no other test touches.
    event_id = 900001

    # Create a dummy replay file
    output_path = @output_dir.join("#{game_id}_#{event_id}_replay.mp4")
    FileUtils.touch(output_path)
    @created_files << output_path

    result = @worker.perform(game_id, event_id)

    assert_equal output_path.to_s, result
    # Should not create a post job since no redis_key provided
    assert_equal 0, RodTheBot::Post.jobs.size
  end

  test "perform retries if EDGE JSON not available" do
    game_id = 2025020660
    event_id = 999999 # Non-existent event
    redis_key = "test_key"

    # Stub download_edge_json to return nil (not available)
    @source.stubs(:edge_json).returns(nil)

    result = @worker.perform(game_id, event_id, redis_key, 0)

    assert_nil result
    # Should schedule a retry
    assert_equal 1, RodTheBot::EdgeReplayWorker.jobs.size
  end

  test "perform does not retry if max retries reached" do
    game_id = 2025020660
    event_id = 999999
    redis_key = "test_key"

    # Stub download_edge_json to return nil
    @source.stubs(:edge_json).returns(nil)

    result = @worker.perform(game_id, event_id, redis_key, 5) # Max retries

    assert_nil result
    # Should not schedule another retry
    assert_equal 0, RodTheBot::EdgeReplayWorker.jobs.size
  end

  test "perform handles missing game data gracefully" do
    game_id = 2025020660
    event_id = 544
    redis_key = "test_key"

    # Stub methods to simulate missing game data
    @source.stubs(:edge_json).returns("/tmp/fake.json")
    @source.stubs(:game_data).returns(nil)

    result = @worker.perform(game_id, event_id, redis_key, 0)

    assert_nil result
    # Should schedule a retry
    assert_equal 1, RodTheBot::EdgeReplayWorker.jobs.size
  end

  test "perform warns with identifiers when unavailable data exhausts its retries" do
    @source.stubs(:edge_json).returns(nil)
    Rails.logger.expects(:warn).with(regexp_matches(/game_id=2025020660 play_id=999999 .*EDGE JSON.*giving up/))
    Rails.logger.stubs(:warn).with(Not(regexp_matches(/giving up/)))

    assert_nil @worker.perform(2025020660, 999999, "test_key", 5)
  end

  test "perform raises unexpected generation errors for Sidekiq instead of rescheduling itself" do
    @source.stubs(:edge_json).returns("/tmp/fake.json")
    @source.stubs(:game_data).returns({"homeTeam" => {}, "awayTeam" => {}})
    generator = mock("generator")
    generator.stubs(:generate).raises(RuntimeError, "ffmpeg encode failed")
    @worker.stubs(:generator).returns(generator)

    error = assert_raises(RuntimeError) { @worker.perform(2025020660, 544, "test_key", 0) }

    assert_equal "ffmpeg encode failed", error.message
    assert_equal 0, RodTheBot::EdgeReplayWorker.jobs.size
    assert_equal 0, RodTheBot::Post.jobs.size
  end

  test "perform raises when building the post for an existing replay fails" do
    event_id = 900002 # Unique to this test; see the shared tmp/edge_replays note above
    output_path = @output_dir.join("2025020660_#{event_id}_replay.mp4")
    FileUtils.touch(output_path)
    @created_files << output_path
    Nhl::GameClient.stubs(:play_by_play).raises(Nhl::RequestError, "play-by-play unavailable")

    assert_raises(Nhl::RequestError) { @worker.perform(2025020660, event_id, "test_key", 0) }

    assert_equal 0, RodTheBot::EdgeReplayWorker.jobs.size
    assert_equal 0, RodTheBot::Post.jobs.size
  end

  test "perform discards a replay whose EDGE data has no frames" do
    @source.stubs(:edge_json).returns("/tmp/fake.json")
    @source.stubs(:game_data).returns({"homeTeam" => {}, "awayTeam" => {}})
    generator = mock("generator")
    generator.stubs(:generate).returns(nil)
    @worker.stubs(:generator).returns(generator)

    assert_nil @worker.perform(2025020660, 544, "test_key", 0)

    assert_equal 0, RodTheBot::EdgeReplayWorker.jobs.size
    assert_equal 0, RodTheBot::Post.jobs.size
  end

  test "worker caps Sidekiq retries so a stale replay is not posted" do
    assert_equal 5, RodTheBot::EdgeReplayWorker.sidekiq_options["retry"]
  end

  test "generate_replay creates video file with valid data" do
    skip "Requires FFmpeg and complex video processing setup"
    # This test would require actual EDGE JSON data and FFmpeg installed
    # Skipping for now as it's an integration test
  end

  test "downloaded EDGE JSON path includes the game id" do
    response = mock("response")
    response.stubs(:is_a?).with(Net::HTTPSuccess).returns(true)
    response.stubs(:body).returns("[]")
    Net::HTTP.any_instance.stubs(:request).returns(response)

    source = RodTheBot::EdgeReplay::Source.new
    path = source.edge_json(2025020660, 544, @output_dir)
    @created_files << path

    assert_equal @output_dir.join("2025020660_ev544.json"), path
  end

  def teardown
    Sidekiq::Worker.clear_all
    @created_files.each do |file|
      File.delete(file) if File.exist?(file)
    end
  end
end

require "test_helper"

class RodTheBot::TeamRankingsWorkerTest < ActiveSupport::TestCase
  ARGS = ["Carolina Hurricanes", "20262027", 2, "Season"].freeze

  setup do
    RodTheBot::Post.jobs.clear
    @team_id = ENV["NHL_TEAM_ID"]
    ENV["NHL_TEAM_ID"] = "12"
  end

  teardown { ENV["NHL_TEAM_ID"] = @team_id }

  test "schedules both team stats posts as a thread" do
    row = RodTheBot::SeasonStats::TeamRankings::STATS.values.index_with(0.5).merge("teamId" => 12)
    Nhl::StatsClient.expects(:team_summary).with(season: "20262027", game_type: 2).returns([row])

    RodTheBot::TeamRankingsWorker.new.perform(*ARGS)

    first, second = RodTheBot::Post.jobs.map { |job| job["args"] }
    assert_includes first[0], "Season stats and NHL ranks for the Carolina Hurricanes (1/2)"
    assert_includes second[0], "Season stats and NHL ranks for the Carolina Hurricanes (2/2)"
    assert_equal first[1]["key"], second[1]["parent_key"]
  end

  test "raises when the NHL request fails so Sidekiq retries" do
    Nhl::StatsClient.stubs(:team_summary).raises(Nhl::RequestError, "HTTP 400")

    assert_raises(Nhl::RequestError) { RodTheBot::TeamRankingsWorker.new.perform(*ARGS) }
    assert_empty RodTheBot::Post.jobs
  end

  test "stops retrying the same day so old failures do not all post on recovery" do
    assert_equal 5, RodTheBot::TeamRankingsWorker.get_sidekiq_options["retry"]
  end

  test "skips the posts when the team is not in the report" do
    Nhl::StatsClient.stubs(:team_summary).returns([])

    RodTheBot::TeamRankingsWorker.new.perform(*ARGS)

    assert_empty RodTheBot::Post.jobs
  end
end

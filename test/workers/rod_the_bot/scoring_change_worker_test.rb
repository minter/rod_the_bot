require "test_helper"

class RodTheBot::ScoringChangeWorkerTest < ActiveSupport::TestCase
  def setup
    @worker = RodTheBot::ScoringChangeWorker.new
    @game_id = "2024010043"
    @play_id = "157"
    @original_play = {
      "details" => {
        "scoringPlayerId" => "8480830",
        "assist1PlayerId" => "8478427",
        "assist2PlayerId" => nil
      }
    }
    @redis_key = "game:#{@game_id}:goal:#{@play_id}"
    # Update to match the new format in the worker
    @scoring_key_pattern = /^#{Regexp.escape(@redis_key)}:scoring:\d+$/
  end

  def test_perform_with_scoring_change
    VCR.use_cassette("nhl_game_#{@game_id}_scoring_change", record: :new_episodes) do
      feed = Nhl::GameClient.play_by_play(@game_id)
      actual_goal_play = feed["plays"].find { |play| play["typeDescKey"] == "goal" }

      return skip("No goal play found in the feed") unless actual_goal_play

      @play_id = actual_goal_play["eventId"].to_s

      # Modify the original play to ensure a change is detected
      modified_original_play = actual_goal_play.deep_dup
      modified_original_play["details"]["assist1PlayerId"] = "8000000"  # Use a non-existent player ID

      # Allow any parameters for Post.perform_async
      RodTheBot::Post.expects(:perform_async).once

      @worker.perform(@game_id, @play_id, modified_original_play, @redis_key)
    end
  end

  def test_perform_without_scoring_change
    VCR.use_cassette("nhl_game_#{@game_id}_no_scoring_change", record: :new_episodes) do
      # Use the actual play data from the API
      feed = Nhl::GameClient.play_by_play(@game_id)
      # Find any actual goal play in the feed
      actual_play = feed["plays"].find { |play| play["typeDescKey"] == "goal" }

      return skip("No goal play found in the feed") unless actual_play

      # Use the actual play ID that exists
      actual_play_id = actual_play["eventId"].to_s

      RodTheBot::Post.expects(:perform_async).never

      @worker.perform(@game_id, actual_play_id, actual_play, @redis_key)
    end
  end

  def test_perform_with_non_goal_play
    VCR.use_cassette("nhl_game_#{@game_id}_non_goal_play", record: :new_episodes) do
      feed = Nhl::GameClient.play_by_play(@game_id)
      non_goal_play = feed["plays"].find { |play| play["typeDescKey"] != "goal" }

      RodTheBot::Post.expects(:perform_async).never

      @worker.perform(@game_id, non_goal_play["eventId"].to_s, @original_play, @redis_key)
    end
  end

  def test_build_players
    VCR.use_cassette("nhl_game_#{@game_id}_build_players", record: :new_episodes) do
      feed = Nhl::GameClient.play_by_play(@game_id)
      players = Nhl::PlayerDirectory.from_game_feed(feed)

      assert_kind_of Nhl::PlayerDirectory, players
      assert_equal "Andrei Svechnikov", players.fetch(8480830).full_name
      assert_equal "37", players.sweater_number(8480830).to_s
    end
  end

  def test_format_post
    VCR.use_cassette("nhl_game_#{@game_id}_format_post", record: :new_episodes) do
      feed = Nhl::GameClient.play_by_play(@game_id)
      play = feed["plays"].find { |p| p["typeDescKey"] == "goal" }
      scoring_team = feed["homeTeam"]
      players = Nhl::PlayerDirectory.from_game_feed(feed)

      post = RodTheBot::ScoringChange::Formatter.new.correction(play: play, scoring_team: scoring_team, players: players)

      assert_match(/🔔 Scoring Change/, post)
      assert_match(/The Hurricanes goal at \d+:\d+ of the 1st Period now reads:/, post)
      assert_match(/🚨 .+ \(\d+\)/, post)
      assert_match(/🍎 .+ \(\d+\)/, post)
      assert_match(/🍎🍎 .+ \(\d+\)/, post)
    end
  end

  def test_overturned_goal_with_challenge
    # Test the Carolina goal that was overturned in game 2025010061
    overturned_game_id = "2025010061"
    overturned_play_id = "687" # Fictional event ID for the overturned goal

    # Create mock original play data for Bradly Nadeau goal
    original_play = {
      "eventId" => 687,
      "timeInPeriod" => "12:17",
      "periodDescriptor" => {"number" => 2},
      "typeDescKey" => "goal",
      "details" => {
        "scoringPlayerId" => 8484203,     # Bradly Nadeau
        "eventOwnerTeamId" => 12,         # Carolina
        "assist1PlayerId" => nil,
        "assist2PlayerId" => nil
      }
    }

    redis_key = "game:#{overturned_game_id}:goal:#{overturned_play_id}"

    VCR.use_cassette("nhl_game_#{overturned_game_id}_overturned_goal", record: :new_episodes) do
      # Mock the Post.perform_async call to verify it gets called with overturn message
      RodTheBot::Post.expects(:perform_async).once.with do |post, options|
        # Verify the post content
        assert_match(/❌ Goal Overturned/, post)
        assert_match(/Carolina goal by Bradly Nadeau/, post)
        assert_match(/12:17 of the 2nd Period/, post)
        assert_match(/offside challenge by Florida/, post)

        # Verify the key structure
        assert_match(/#{Regexp.escape(redis_key)}:overturn:\d+/, options["key"])
        assert_equal redis_key, options["parent_key"]
        assert_equal redis_key, options["root_key"]

        true
      end

      @worker.perform(overturned_game_id, overturned_play_id, original_play, redis_key)
    end
  end

  RECHECK_FEED = {
    "homeTeam" => {"id" => 12, "abbrev" => "CAR", "commonName" => {"default" => "Hurricanes"}},
    "awayTeam" => {"id" => 3, "abbrev" => "NYR", "commonName" => {"default" => "Rangers"}},
    "rosterSpots" => [
      {"playerId" => 8478427, "teamId" => 12, "sweaterNumber" => 20,
       "firstName" => {"default" => "Sebastian"}, "lastName" => {"default" => "Aho"}},
      {"playerId" => 8482093, "teamId" => 12, "sweaterNumber" => 24,
       "firstName" => {"default" => "Seth"}, "lastName" => {"default" => "Jarvis"}},
      {"playerId" => 8480830, "teamId" => 12, "sweaterNumber" => 37,
       "firstName" => {"default" => "Andrei"}, "lastName" => {"default" => "Svechnikov"}}
    ],
    "plays" => [
      {
        "eventId" => 244, "typeDescKey" => "goal", "timeInPeriod" => "10:38",
        "periodDescriptor" => {"number" => 1},
        "details" => {
          "eventOwnerTeamId" => 12,
          "scoringPlayerId" => 8478427, "scoringPlayerTotal" => 10,
          "assist1PlayerId" => 8482093, "assist1PlayerTotal" => 12,
          "assist2PlayerId" => 8480830, "assist2PlayerTotal" => 9
        }
      }
    ]
  }.freeze

  def recheck_goal
    RECHECK_FEED["plays"].first.deep_dup
  end

  def stub_recheck_feed
    Nhl::GameClient.stubs(:play_by_play).returns(RECHECK_FEED.deep_dup)
    RodTheBot::ScoringChange::Images.stubs(:for).returns([])
  end

  def test_unchanged_goal_schedules_the_next_recheck_with_the_same_baseline
    stub_recheck_feed
    RodTheBot::Post.expects(:perform_async).never

    @worker.perform("2026020359", 244, recheck_goal, "game:2026020359:goal:244")

    job = RodTheBot::ScoringChangeWorker.jobs.sole
    assert_equal ["2026020359", 244, recheck_goal, "game:2026020359:goal:244", 1], job["args"]
    assert_in_delta 20.minutes.from_now.to_f, job["at"], 5
  end

  def test_late_correction_is_posted_and_becomes_the_baseline_for_later_rechecks
    stub_recheck_feed
    posted_without_second_assist = recheck_goal
    posted_without_second_assist["details"].delete("assist2PlayerId")

    RodTheBot::Post.expects(:perform_async).once.with do |post, options|
      assert_match(/🔔 Scoring Change/, post)
      assert_match(/🍎🍎 #37 Andrei Svechnikov \(9\)/, post)
      assert_equal "game:2026020359:goal:244", options["root_key"]
      true
    end

    @worker.perform("2026020359", 244, posted_without_second_assist, "game:2026020359:goal:244", 2)

    job = RodTheBot::ScoringChangeWorker.jobs.sole
    assert_equal recheck_goal, job["args"][2]
    assert_equal 3, job["args"][4]
    assert_in_delta 2.hours.from_now.to_f, job["at"], 5
  end

  def test_last_recheck_does_not_schedule_another
    stub_recheck_feed
    RodTheBot::Post.expects(:perform_async).never

    @worker.perform("2026020359", 244, recheck_goal, "game:2026020359:goal:244", RodTheBot::ScoringChangeWorker::RECHECK_DELAYS.size)

    assert_empty RodTheBot::ScoringChangeWorker.jobs
  end

  def test_reported_overturn_stops_rechecking
    feed = RECHECK_FEED.deep_dup
    feed["plays"] = [{
      "eventId" => 250, "typeDescKey" => "stoppage", "timeInPeriod" => "10:38",
      "periodDescriptor" => {"number" => 1}, "details" => {"reason" => "chlg-vis-off-side"}
    }]
    Nhl::GameClient.stubs(:play_by_play).returns(feed)
    RodTheBot::Post.expects(:perform_async).once.with { |post, _| post.include?("❌ Goal Overturned") }

    @worker.perform("2026020359", 244, recheck_goal, "game:2026020359:goal:244")

    assert_empty RodTheBot::ScoringChangeWorker.jobs
  end

  def test_no_challenge_found_for_missing_goal
    # Test when a goal is missing but there's no challenge event nearby
    overturned_game_id = "2025010061"
    fake_play_id = "999999" # Non-existent play ID

    original_play = {
      "eventId" => 999999,
      "timeInPeriod" => "05:30",  # Time with no challenge events nearby
      "periodDescriptor" => {"number" => 1},
      "typeDescKey" => "goal",
      "details" => {
        "scoringPlayerId" => 8484203,
        "eventOwnerTeamId" => 12
      }
    }

    redis_key = "game:#{overturned_game_id}:goal:#{fake_play_id}"

    VCR.use_cassette("nhl_game_#{overturned_game_id}_no_challenge", record: :new_episodes) do
      # Should not post anything when no challenge is found
      RodTheBot::Post.expects(:perform_async).never

      @worker.perform(overturned_game_id, fake_play_id, original_play, redis_key)
    end
  end
end

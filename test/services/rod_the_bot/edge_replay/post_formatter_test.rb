require "test_helper"

class RodTheBot::EdgeReplay::PostFormatterTest < ActiveSupport::TestCase
  FEED = {
    "homeTeam" => {"id" => 3, "abbrev" => "NYR"},
    "awayTeam" => {"id" => 12, "abbrev" => "CAR"},
    "rosterSpots" => [
      {"playerId" => 8478427, "teamId" => 12, "sweaterNumber" => 20,
       "firstName" => {"default" => "Sebastian"}, "lastName" => {"default" => "Aho"}},
      {"playerId" => 8482093, "teamId" => 12, "sweaterNumber" => 24,
       "firstName" => {"default" => "Seth"}, "lastName" => {"default" => "Jarvis"}},
      {"playerId" => 8480830, "teamId" => 12, "sweaterNumber" => 37,
       "firstName" => {"default" => "Andrei"}, "lastName" => {"default" => "Svechnikov"}}
    ]
  }.freeze

  setup do
    @players = Nhl::PlayerDirectory.from_game_feed(FEED)
    @formatter = RodTheBot::EdgeReplay::PostFormatter.new
  end

  test "formats the scorer, assists, time, and score" do
    play = {
      "timeInPeriod" => "12:34",
      "periodDescriptor" => {"number" => 2},
      "details" => {
        "eventOwnerTeamId" => 12,
        "scoringPlayerId" => 8478427,
        "assist1PlayerId" => 8482093,
        "assist2PlayerId" => 8480830,
        "awayScore" => 2,
        "homeScore" => 1
      }
    }

    assert_equal(
      "📊 EDGE replay: #20 Sebastian Aho (CAR) scores at 12:34 of the 2nd Period. " \
      "Assisted by #24 Seth Jarvis, #37 Andrei Svechnikov. Score: CAR 2 - NYR 1",
      @formatter.format(play, @players, FEED)
    )
  end

  test "omits the assist sentence for an unassisted goal and defaults missing scores to zero" do
    play = {
      "timeInPeriod" => "00:45",
      "periodDescriptor" => {"number" => 1},
      "details" => {"eventOwnerTeamId" => 12, "scoringPlayerId" => 8478427, "awayScore" => 1}
    }

    assert_equal(
      "📊 EDGE replay: #20 Sebastian Aho (CAR) scores at 00:45 of the 1st Period. Score: CAR 1 - NYR 0",
      @formatter.format(play, @players, FEED)
    )
  end
end

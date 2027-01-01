require "test_helper"

class RodTheBot::SeasonStats::TeamRankingsTest < ActiveSupport::TestCase
  test "ranks higher values first" do
    rows = [row(1, "goalsForPerGame" => 3.1), row(12, "goalsForPerGame" => 4.225), row(3, "goalsForPerGame" => 4.5)]

    assert_equal({value: 4.23, rank: "2nd"}, rankings(rows)[:average_goals_scored])
  end

  test "ranks lower values first for stats against" do
    rows = [
      row(1, "goalsAgainstPerGame" => 3.1, "shotsAgainstPerGame" => 20.0),
      row(12, "goalsAgainstPerGame" => 2.175, "shotsAgainstPerGame" => 22.775)
    ]

    assert_equal({value: 2.18, rank: "1st"}, rankings(rows)[:average_goals_allowed])
    assert_equal({value: 22.78, rank: "2nd"}, rankings(rows)[:shots_allowed_per_game])
  end

  test "formats percentages" do
    assert_equal({value: "25.2%", rank: "1st"}, rankings([row(12, "powerPlayPct" => 0.251908)])[:power_play_percentage])
  end

  test "gives tied teams the same rank" do
    rows = [row(1, "pointPct" => 0.6), row(12, "pointPct" => 0.6), row(3, "pointPct" => 0.5)]

    assert_equal "1st", rankings(rows)[:points_percentage][:rank]
  end

  test "returns nil when the team is not in the report" do
    assert_nil rankings([row(1, {})])
  end

  private

  def rankings(rows)
    RodTheBot::SeasonStats::TeamRankings.calculate(rows, team_id: 12)
  end

  def row(team_id, stats)
    RodTheBot::SeasonStats::TeamRankings::STATS.values.index_with(0.5).merge(stats, "teamId" => team_id)
  end
end

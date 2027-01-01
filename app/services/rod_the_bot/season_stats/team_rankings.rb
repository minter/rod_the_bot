module RodTheBot
  module SeasonStats
    # Turns league-wide team summary rows into one team's value and NHL rank for each stat.
    class TeamRankings
      STATS = {
        faceoff_percentage: "faceoffWinPct",
        average_goals_scored: "goalsForPerGame",
        average_goals_allowed: "goalsAgainstPerGame",
        shots_per_game: "shotsForPerGame",
        shots_allowed_per_game: "shotsAgainstPerGame",
        points_percentage: "pointPct",
        power_play_percentage: "powerPlayPct",
        penalty_kill_percentage: "penaltyKillPct"
      }.freeze

      class << self
        def calculate(rows, team_id:)
          team = rows.find { |row| row["teamId"] == team_id }
          return unless team

          STATS.transform_values do |stat|
            value = team[stat]
            {value: format_value(stat, value), rank: rank(stat, value, rows.filter_map { |row| row[stat] }).ordinalize}
          end
        end

        private

        # Fewer is better for stats against. Tied teams share a rank.
        def rank(stat, value, league_values)
          1 + league_values.count { |other| stat.include?("Against") ? other < value : other > value }
        end

        def format_value(stat, value)
          stat.end_with?("Pct") ? "#{(value * 100).round(1)}%" : value.round(2)
        end
      end
    end
  end
end

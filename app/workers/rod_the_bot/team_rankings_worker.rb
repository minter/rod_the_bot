module RodTheBot
  # Posts the team's season stats and NHL ranks. Separate from SeasonStatsWorker so that
  # a stats API failure cannot block the goalie and leaderboard posts.
  class TeamRankingsWorker
    include Sidekiq::Worker
    include WorkerErrorHandling

    # Retries last about ten minutes. With Sidekiq's default of several weeks, a long
    # outage would queue a job per game day that all post at once on recovery.
    sidekiq_options retry: 5

    def perform(team_name, season, game_type, season_type)
      rows = Nhl::StatsClient.team_summary(season: season, game_type: game_type)
      rankings = SeasonStats::TeamRankings.calculate(rows, team_id: ENV["NHL_TEAM_ID"].to_i)
      return discard_job("team missing from summary report", season: season, game_type: game_type) unless rankings

      presentation = SeasonStats::Formatter.new(season_type: season_type, team_name: team_name)
      key_prefix = "season_stats:#{season}:#{season_type}:#{Time.now.strftime("%Y%m%d")}"
      first_key = "#{key_prefix}:1"

      RodTheBot::Post.perform_in(75.minutes, presentation.team_rankings(rankings, part: 1), {"key" => first_key})
      RodTheBot::Post.perform_in(
        76.minutes,
        presentation.team_rankings(rankings, part: 2),
        {"key" => "#{key_prefix}:2", "parent_key" => first_key}
      )
    rescue Nhl::RequestError => e
      retry_job(e, season: season, game_type: game_type, operation: "team_rankings")
    end
  end
end

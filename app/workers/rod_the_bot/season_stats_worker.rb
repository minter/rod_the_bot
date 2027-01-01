module RodTheBot
  class SeasonStatsWorker
    include Sidekiq::Worker
    include ActionView::Helpers::TextHelper

    def perform(your_team)
      return if Nhl::SeasonCalendar.preseason?

      @season = nil
      @season_type = nil
      @season_type_id = nil
      season = Nhl::SeasonCalendar.current_season
      game_type = Nhl::SeasonCalendar.postseason? ? 3 : 2
      skater_stats, goalie_stats = collect_roster_stats(season: season, game_type: game_type)
      return if skater_stats.empty? || goalie_stats.empty?

      presentation = SeasonStats::Formatter.new(season_type: @season_type, team_name: your_team)
      leaders = ->(stat) { with_display_names(top_skaters(skater_stats, stat)) }

      goalie_post = presentation.goalie(with_display_names(goalie_stats))
      skater_points_leader_post = presentation.skaters(leaders.call(:points), :points, icon: "📈", title: "points leaders") { |p| "#{p[:name]}: #{p[:points]} #{"point".pluralize(p[:points])}, (#{p[:goals]} G, #{p[:assists]} A)" }
      time_on_ice_leader_post = presentation.skaters(leaders.call(:time_on_ice), :time_on_ice, icon: "⏱️", title: "time on ice leaders") { |p| "#{p[:name]}: #{Time.at(p[:time_on_ice]).strftime("%M:%S")}" }
      goal_leader_post = presentation.skaters(leaders.call(:goals), :goals, icon: "🚨", title: "goal scoring leaders") { |p| "#{p[:name]}: #{p[:goals]} #{"goal".pluralize(p[:goals])}" }
      assist_leader_post = presentation.skaters(leaders.call(:assists), :assists, icon: "🏒", title: "assist leaders") { |p| "#{p[:name]}: #{p[:assists]} #{"assist".pluralize(p[:assists])}" }
      pim_leader_post = presentation.skaters(leaders.call(:pim), :pim, icon: "🚔", title: "penalty minute leaders") { |p| "#{p[:name]}: #{p[:pim]} #{"min".pluralize(p[:pim])}" }

      # Schedule the posts with delays
      RodTheBot::Post.perform_in(30.minutes, goalie_post)
      # A leaderboard is nil when no skater has a non-zero value, as in the first days of a season.
      RodTheBot::Post.perform_in(45.minutes, time_on_ice_leader_post) if time_on_ice_leader_post
      RodTheBot::Post.perform_in(46.minutes, pim_leader_post) if pim_leader_post
      RodTheBot::Post.perform_in(60.minutes, skater_points_leader_post) if skater_points_leader_post
      RodTheBot::Post.perform_in(61.minutes, goal_leader_post) if goal_leader_post
      RodTheBot::Post.perform_in(62.minutes, assist_leader_post) if assist_leader_post

      RodTheBot::TeamRankingsWorker.perform_async(your_team, season, game_type, @season_type)
    end

    def collect_roster_stats(season: Nhl::SeasonCalendar.current_season, game_type: 2)
      skater_stats = {}
      goalie_stats = {}
      roster = Nhl::PlayerClient.club_stats(
        ENV["NHL_TEAM_ABBREVIATION"],
        season: season,
        game_type: game_type
      )
      @season = roster["season"]
      @season_type_id = roster["gameType"]
      unless @season.to_s == season.to_s && @season_type_id.to_i == game_type.to_i
        Rails.logger.warn "SeasonStatsWorker: Expected season #{season}/#{game_type}, got #{@season || "none"}/#{@season_type_id || "none"}"
        return [skater_stats, goalie_stats]
      end

      @season_type = case roster["gameType"]
      when 1
        "Preseason"
      when 2
        "Season"
      when 3
        "Playoff"
      end

      roster.fetch("skaters", []).each do |player|
        skater_stats[player["playerId"]] = {
          name: club_stats_name(player),
          games: player["gamesPlayed"],
          goals: player["goals"],
          assists: player["assists"],
          points: player["points"],
          plus_minus: player["plusMinus"],
          pim: player["penaltyMinutes"],
          time_on_ice: player["avgTimeOnIcePerGame"]
        }
      end

      roster.fetch("goalies", []).each do |player|
        goalie_stats[player["playerId"]] = {
          name: club_stats_name(player),
          games: player["gamesPlayed"],
          wins: player["wins"],
          losses: player["losses"],
          overtime_losses: player["overtimeLosses"],
          save_percentage: sprintf("%.3f", player["savePercentage"].round(3)),
          goals_against_average: sprintf("%.2f", player["goalsAgainstAverage"].round(2))
        }
      end
      [skater_stats, goalie_stats]
    end

    def club_stats_name(player)
      Nhl::PlayerIdentity.from_landing(player, player_id: player["playerId"]).full_name
    end

    def with_display_names(players)
      players.map { |id, stats| [id, stats.merge(name: display_name(id, stats[:name]))] }
    end

    # club-stats has no sweater number. The current roster supplies it, and a
    # player landing covers someone still with the organization but off the NHL
    # roster, such as a player assigned to the AHL. A traded player's landing
    # shows the new team's number, so that player keeps the plain club-stats name.
    def display_name(player_id, fallback)
      identity = player_directory.resolve(player_id)
      return fallback unless identity.team_abbreviation == ENV["NHL_TEAM_ABBREVIATION"] && identity.sweater_number.present?

      identity.name_with_number
    rescue Nhl::RequestError => e
      Rails.logger.warn "SeasonStatsWorker: Could not resolve sweater number for player_id=#{player_id}: #{e.message}"
      fallback
    end

    def player_directory
      @player_directory ||= Nhl::PlayerDirectory.for_team(ENV["NHL_TEAM_ABBREVIATION"])
    end

    def top_skaters(skater_stats, stat_key, limit: 5)
      skater_stats.reject { |_, v| v[stat_key].to_f.zero? }
        .sort_by { |_, v| v[stat_key] }
        .last(limit)
        .reverse
    end
  end
end

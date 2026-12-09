module RodTheBot
  class PregameStatsWorker
    include Sidekiq::Worker

    def perform(game_id)
      @game_id = game_id

      # Get the roster for this game
      roster = Nhl::PlayerDirectory.for_game(game_id)

      # Store pre-game career stats for all players in the game
      roster.each do |player|
        store_pregame_stats(player.id)
      end
    end

    private

    def store_pregame_stats(player_id)
      career_stats = Nhl::PlayerClient.career_totals(player_id)
      return if career_stats.empty?

      # Store in Redis with expiration (keep for 7 days)
      redis_key_prefix = "pregame:#{@game_id}:player:#{player_id}"

      REDIS.setex("#{redis_key_prefix}:goals", 604800, career_stats["goals"] || 0)
      REDIS.setex("#{redis_key_prefix}:assists", 604800, career_stats["assists"] || 0)
      REDIS.setex("#{redis_key_prefix}:points", 604800, career_stats["points"] || 0)

      # For goalies, also store wins and shutouts
      if career_stats.key?("wins")
        REDIS.setex("#{redis_key_prefix}:wins", 604800, career_stats["wins"] || 0)
        REDIS.setex("#{redis_key_prefix}:shutouts", 604800, career_stats["shutouts"] || 0)
      end
    end
  end
end

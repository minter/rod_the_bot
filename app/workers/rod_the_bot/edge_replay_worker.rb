require "fileutils"

module RodTheBot
  class EdgeReplayWorker
    include Sidekiq::Worker
    include WorkerErrorHandling

    # Sidekiq's first five retries span about seven minutes. A replay that still fails
    # after that is stale, so it goes to the dead set instead of posting hours late.
    sidekiq_options retry: 5

    # EDGE tracking data appears a minute or two after the goal.
    UNAVAILABLE_RETRY_LIMIT = 5
    UNAVAILABLE_RETRY_DELAY = 90.seconds

    def perform(game_id, event_id, redis_key = nil, retry_count = 0)
      Rails.logger.info "EdgeReplayWorker: Generating replay for game #{game_id}, event #{event_id} (attempt #{retry_count + 1})"

      output_dir = Rails.root.join("tmp", "edge_replays")
      FileUtils.mkdir_p(output_dir)

      # A Sidekiq retry after a failed post reuses the replay generated the first time.
      output_path = output_dir.join("#{game_id}_#{event_id}_replay.mp4")
      if output_path.exist?
        Rails.logger.info "EdgeReplayWorker: Replay already exists at #{output_path}, skipping generation"
        post_edge_replay(game_id, event_id, output_path.to_s, redis_key) if redis_key
        return output_path.to_s
      end

      edge_json_path = source.edge_json(game_id, event_id, output_dir)
      return reschedule_unavailable("EDGE JSON", game_id, event_id, redis_key, retry_count) unless edge_json_path

      game_data = source.game_data(game_id)
      return reschedule_unavailable("game data", game_id, event_id, redis_key, retry_count) unless game_data

      unless generate_replay(edge_json_path, output_path, game_data: game_data)
        return discard_job("EDGE data has no frames", game_id: game_id, play_id: event_id)
      end

      Rails.logger.info "EdgeReplayWorker: Generated replay at #{output_path}"
      post_edge_replay(game_id, event_id, output_path.to_s, redis_key) if redis_key

      output_path.to_s
    rescue Nhl::RequestError => e
      retry_job(e, game_id: game_id, play_id: event_id, operation: "fetch_edge_replay_data")
    rescue => e
      retry_job(e, game_id: game_id, play_id: event_id, operation: "generate_edge_replay")
    end

    private

    # Bounded wait for data the NHL publishes shortly after the goal. Only a replay that
    # will be posted (redis_key present) is worth waiting for.
    def reschedule_unavailable(resource, game_id, event_id, redis_key, retry_count)
      if redis_key.nil? || retry_count >= UNAVAILABLE_RETRY_LIMIT
        Rails.logger.warn "EdgeReplayWorker: game_id=#{game_id} play_id=#{event_id} #{resource} unavailable after #{retry_count + 1} attempts, giving up"
        return nil
      end

      Rails.logger.info "EdgeReplayWorker: game_id=#{game_id} play_id=#{event_id} #{resource} not available yet, retry #{retry_count + 1}/#{UNAVAILABLE_RETRY_LIMIT}"
      self.class.perform_in(UNAVAILABLE_RETRY_DELAY, game_id, event_id, redis_key, retry_count + 1)
      nil
    end

    def generate_replay(input_json_path, output_path, options = {})
      options = renderer.default_options.merge(options)
      generator.generate(input_json_path, output_path, options: options)
    end

    def post_edge_replay(game_id, event_id, video_path, redis_key)
      # Fetch play data to format post text
      pbp_feed = Nhl::GameClient.play_by_play(game_id)
      pbp_play = Nhl::GameClient.play(game_id, event_id)
      return unless pbp_play && pbp_play["typeDescKey"] == "goal"

      # Get roster data
      players = Nhl::PlayerDirectory.for_game(game_id)

      # Format post text
      post_text = post_formatter.format(pbp_play, players, pbp_feed)

      # Create a unique key for this EDGE replay post
      edge_replay_key = "#{redis_key}:edge_replay:#{Time.now.to_i}"

      # Determine parent_key: Use most recent reply if it exists, otherwise use goal post (root)
      # Threading: Goal (root) -> most recent reply -> next reply -> etc.
      # The Post worker will atomically update last_reply_key after successful posting
      last_reply_tracker_key = "#{redis_key}:last_reply_key"
      last_reply_key = REDIS.get(last_reply_tracker_key)

      # Use last reply as parent if it exists, otherwise use root (goal post)
      parent_key = last_reply_key || redis_key

      if last_reply_key
        Rails.logger.info "EdgeReplayWorker: Replying to most recent reply with key: #{parent_key}"
      else
        Rails.logger.info "EdgeReplayWorker: No previous replies, replying to goal post (root) with key: #{parent_key}"
      end

      # Post as reply - Post worker will update last_reply_key after successful post
      RodTheBot::Post.perform_async(
        post_text,
        {
          "key" => edge_replay_key,
          "parent_key" => parent_key,
          "video_file_path" => video_path,
          "root_key" => redis_key
        }
      )
    end

    def post_formatter
      @post_formatter ||= EdgeReplay::PostFormatter.new
    end

    def encoder
      @encoder ||= EdgeReplay::Encoder.new(command_runner: command_runner)
    end

    def generator
      @generator ||= EdgeReplay::Generator.new(renderer: renderer.method(:render), encoder: encoder)
    end

    def command_runner
      @command_runner ||= EdgeReplay::CommandRunner.new
    end

    def renderer
      @renderer ||= EdgeReplay::Renderer.new(source: source, command_runner: command_runner)
    end

    def source
      @source ||= EdgeReplay::Source.new
    end
  end
end

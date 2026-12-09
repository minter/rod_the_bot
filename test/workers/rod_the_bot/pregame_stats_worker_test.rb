require "test_helper"

class RodTheBot::PregameStatsWorkerTest < ActiveSupport::TestCase
  GAME_ID = "2026020444"
  KOCHETKOV = 8481611

  setup do
    Rails.cache.clear
    REDIS.del(*%w[goals assists points wins shutouts].map { |stat| key(stat) })
    Nhl::PlayerDirectory.stubs(:for_game).with(GAME_ID).returns(
      [Nhl::PlayerIdentity.new(id: KOCHETKOV, first_name: "Pyotr", last_name: "Kochetkov", position: "G")]
    )
  end

  test "stores a goalie's career points even though the landing omits them" do
    Nhl::PlayerClient.stubs(:get_json).with("/player/#{KOCHETKOV}/landing").returns(
      "position" => "G",
      "careerTotals" => {"regularSeason" => {"goals" => 0, "assists" => 3, "wins" => 80, "shutouts" => 9}}
    )

    RodTheBot::PregameStatsWorker.new.perform(GAME_ID)

    assert_equal %w[0 3 3 80 9], %w[goals assists points wins shutouts].map { |stat| REDIS.get(key(stat)) }
  end

  test "stores nothing for a player without career totals" do
    Nhl::PlayerClient.stubs(:get_json).with("/player/#{KOCHETKOV}/landing").returns("position" => "G")

    RodTheBot::PregameStatsWorker.new.perform(GAME_ID)

    assert_nil REDIS.get(key("points"))
  end

  private

  def key(stat)
    "pregame:#{GAME_ID}:player:#{KOCHETKOV}:#{stat}"
  end
end

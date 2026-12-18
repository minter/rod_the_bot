require "test_helper"

class RodTheBot::Penalty::PostBuilderTest < ActiveSupport::TestCase
  setup do
    @players = Nhl::PlayerDirectory.new([
      Nhl::PlayerIdentity.new(id: 1, first_name: "Seth", last_name: "Jarvis", sweater_number: 24, team_id: 12),
      Nhl::PlayerIdentity.new(id: 2, first_name: "Jordan", last_name: "Staal", sweater_number: 11, team_id: 12)
    ])
    @teams = [{"commonName" => {"default" => "Hurricanes"}}, {"commonName" => {"default" => "Rangers"}}]
    @builder = RodTheBot::Penalty::PostBuilder.new
  end

  test "formats a standard penalty and alternate server" do
    post = @builder.build(play: play("MIN", "cross-checking", served: 2), players: @players, your_team: @teams[0], their_team: @teams[1], tracked_team_id: 12)

    assert_includes post, "🙃 Hurricanes Penalty"
    assert_includes post, "#24 Seth Jarvis - Cross-Checking"
    assert_includes post, "2 minute Minor penalty at 12:34 of the 2nd Period"
    assert_includes post, "Penalty served by #11 Jordan Staal"
  end

  test "formats a penalty shot" do
    post = @builder.build(play: play("PS", "ps-hooking-on-breakaway"), players: @players, your_team: @teams[0], their_team: @teams[1], tracked_team_id: 12)

    assert_includes post, "#24 Seth Jarvis - Hooking on Breakaway"
    assert_includes post, "penalty shot awarded"
  end

  test "formats a game misconduct without a blank severity" do
    post = build(play("GAM", "game-misconduct", duration: 10))

    assert_includes post, "#24 Seth Jarvis - Game Misconduct"
    assert_includes post, "That's a game misconduct at 12:34 of the 2nd Period"
  end

  test "formats a misconduct" do
    post = build(play("MIS", "instigator-misconduct", duration: 10))

    assert_includes post, "#24 Seth Jarvis - Instigator Misconduct"
    assert_includes post, "That's a 10 minute misconduct at 12:34 of the 2nd Period"
  end

  test "formats a match penalty and alternate server" do
    post = build(play("MAT", "match-penalty", duration: 5, served: 2))

    assert_includes post, "#24 Seth Jarvis - Match Penalty"
    assert_includes post, "That's a 5 minute Match penalty at 12:34 of the 2nd Period"
    assert_includes post, "Penalty served by #11 Jordan Staal"
  end

  test "omits the severity for an unrecognized penalty type" do
    post = build(play("XYZ", "hooking"))

    assert_includes post, "That's a 2 minute penalty at 12:34 of the 2nd Period"
  end

  test "formats a head coach game misconduct for the tracked team" do
    post = @builder.build_head_coach(play: coach_play(12), coach_name: "Rod Brind'Amour", your_team: @teams[0], their_team: @teams[1], tracked_team_id: 12)

    assert_equal "🙃 Hurricanes Penalty\n\nHead Coach Rod Brind'Amour - Game Misconduct\n\nThat's a game misconduct at 12:34 of the 2nd Period\n", post
  end

  test "formats an opposing head coach game misconduct without a name" do
    post = @builder.build_head_coach(play: coach_play(3), coach_name: nil, your_team: @teams[0], their_team: @teams[1], tracked_team_id: 12)

    assert_equal "😵‍💫 Rangers Penalty!\n\nHead Coach - Game Misconduct\n\nThat's a game misconduct at 12:34 of the 2nd Period\n", post
  end

  test "recognizes only head coach penalties" do
    assert @builder.head_coach_penalty?(coach_play(12))
    refute @builder.head_coach_penalty?(play("GAM", "game-misconduct", duration: 10))
  end

  private

  def build(play)
    @builder.build(play: play, players: @players, your_team: @teams[0], their_team: @teams[1], tracked_team_id: 12)
  end

  def play(type, description, served: nil, duration: 2)
    {"details" => {"typeCode" => type, "descKey" => description, "duration" => duration, "committedByPlayerId" => 1, "servedByPlayerId" => served}, "periodDescriptor" => {"number" => 2}, "timeInPeriod" => "12:34"}
  end

  def coach_play(team_id)
    {"details" => {"typeCode" => "GAM", "descKey" => "game-misconduct-head-coach", "duration" => 0, "eventOwnerTeamId" => team_id}, "periodDescriptor" => {"number" => 2}, "timeInPeriod" => "12:34"}
  end
end

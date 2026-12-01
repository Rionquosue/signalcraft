# frozen_string_literal: true

require "test_helper"

# Tracked links, redirects and click logging (design specifications/09).
class TrackedLinksTest < ActionDispatch::IntegrationTest
  BROWSER = { "User-Agent" => "Mozilla/5.0 (X11; Linux x86_64) Firefox/140.0", "Accept" => "text/html,application/xhtml+xml" }.freeze

  setup do
    use_fake_addon!
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "link_placement" => "in_post" }))
    ApprovedLinkDomain.create!(workspace: workspaces(:studio), domain: "shop.example.com")
  end

  def link_for(text)
    target = new_target(body: text)
    target.post.update!(body: text)
    snapshot, = Publishing::Snapshot.build(target.reload)
    [target, snapshot["text"]]
  end

  def code_in(text) = text[%r{/r/([A-Za-z0-9]{10})}, 1]

  test "approved destinations become this target's short link; other links stay as typed" do
    target, text = link_for("New game https://shop.example.com/game. Also https://elsewhere.test/x")
    link = TrackedLink.sole
    assert_equal ["https://shop.example.com/game", target.id], [link.destination_url, link.post_target_id]
    assert_equal "New game #{link.short_url}. Also https://elsewhere.test/x", text
    _again, text_again = link_for("Again https://shop.example.com/game")
    assert_equal 2, TrackedLink.count, "each target gets its own link"
    refute_equal code_in(text), code_in(text_again)
  end

  test "captions that are not clickable, and servers with tracking off, keep the text" do
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "link_placement" => "profile_only" }))
    assert_equal "Buy https://shop.example.com/game", link_for("Buy https://shop.example.com/game").last
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "link_placement" => "in_post" }))
    with_settings(tracked_links: "off") do
      assert_equal "Buy https://shop.example.com/game", link_for("Buy https://shop.example.com/game").last
    end
  end

  test "a browser click is logged as human and redirected with UTM tags, without cookies or IP addresses" do
    target, text = link_for("https://shop.example.com/game?ref=1")
    get "/r/#{code_in(text)}", headers: BROWSER.merge("Referer" => "https://bsky.app/profile/x/post/1")
    assert_response :found
    assert_equal "https://shop.example.com/game?ref=1&utm_source=bluesky&utm_medium=social&utm_campaign=#{target.post_id}",
                 response.location
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_nil response.headers["Set-Cookie"]
    click = LinkClick.sole
    assert_equal [false, "bsky.app", 16], [click.is_bot, click.referrer_host, click.visitor_digest.bytesize]
    refute_includes click.attributes.values.map(&:to_s).join, "127.0.0.1"
    assert_equal [1, 1, 0], LinkClickDaily_values(click.tracked_link_id)
  end

  test "preview fetchers and non-browser requests are bots; HEAD and unknown codes are not logged" do
    _target, text = link_for("https://shop.example.com/a")
    code = code_in(text)
    get "/r/#{code}", headers: { "User-Agent" => "Mozilla/5.0 (compatible; Mastodon/4.3; +https://social.example/)", "Accept" => "text/html" }
    get "/r/#{code}", headers: { "User-Agent" => "Mozilla/5.0", "Accept" => "application/json" }
    head "/r/#{code}", headers: BROWSER
    get "/r/Zzzzzzzzzz", headers: BROWSER
    assert_response :not_found
    assert_equal %w[known_agent not_browser], LinkClick.order(:id).pluck(:bot_reason)
    assert_equal [0, 0, 2], LinkClickDaily_values(TrackedLink.sole.id)
  end

  test "a burst of distinct visitors right after publishing is classified as bots" do
    target, text = link_for("https://shop.example.com/a")
    target.update_columns(state: "published", published_at: Time.current, remote_post_id: "1")
    with_settings(bot_burst_threshold: 3) do
      5.times { |i| get "/r/#{code_in(text)}", headers: BROWSER, env: { "REMOTE_ADDR" => "10.0.0.#{i + 1}" } }
    end
    assert_equal [nil, nil, nil, "publish_burst", "publish_burst"], LinkClick.order(:id).pluck(:bot_reason)
  end

  test "visitor digests change every day and old secrets and raw clicks are deleted" do
    today = VisitorDigestSecret.digest("192.0.2.1", "UA")
    tomorrow = VisitorDigestSecret.digest("192.0.2.1", "UA", now: 1.day.from_now)
    refute_equal today, tomorrow
    assert_equal 0, VisitorDigestSecret.cleanup!
    assert_equal 1, VisitorDigestSecret.cleanup!(now: 3.days.from_now)
    _target, text = link_for("https://shop.example.com/a")
    get "/r/#{code_in(text)}", headers: BROWSER
    assert_equal 1, Links::Clicks.cleanup!(now: 91.days.from_now)
  end

  test "owners manage the approved sites" do
    sign_in_as users(:alice)
    post settings_link_domains_path, params: { workspace_id: workspaces(:studio).id, approved_link_domain: { domain: "WWW.Store.Example" } }
    assert ApprovedLinkDomain.exists?(domain: "store.example")
    post settings_link_domains_path, params: { workspace_id: workspaces(:studio).id, approved_link_domain: { domain: "not a domain" } }
    assert_response :unprocessable_content
    delete settings_link_domain_path("store.example", workspace_id: workspaces(:studio).id)
    refute ApprovedLinkDomain.exists?(domain: "store.example")

    sign_in_as users(:bob)
    get settings_link_domains_path
    assert_redirected_to root_path
  end

  private

  def LinkClickDaily_values(link_id) # rubocop:disable Naming/MethodName
    LinkClick.connection.select_rows("SELECT human_clicks, unique_visitors, bot_clicks FROM link_click_daily WHERE tracked_link_id = #{LinkClick.connection.quote(link_id)}").sole
  end

  test "turning Track clicks off for one copy keeps its original link (11-1)" do
    target = new_target(body: "Buy https://shop.example.com/game")
    target.post.update!(body: "Buy https://shop.example.com/game")
    sign_in_as users(:bob)
    get edit_post_path(target.post, target: target.id)
    assert_select "#post_target_track_links[checked]"

    patch post_target_path(target), params: { post_target: { body: "Buy https://shop.example.com/game", track_links: "0" } }
    refute target.reload.track_links
    snapshot, = Publishing::Snapshot.build(target)
    assert_equal "Buy https://shop.example.com/game", snapshot["text"]
    assert_equal 0, TrackedLink.count
  end

  test "profile links: added on the Accounts page, hinted in the composer, removed links answer 410 (11-1)" do
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "link_placement" => "profile_only" }))
    account = social_accounts(:studio_bluesky)
    sign_in_as users(:bob)
    get accounts_path
    assert_select "#profile-links-#{account.id}"

    post account_profile_links_path(account), params: { destination_url: "https://elsewhere.test/x" }
    assert_match(/Tracked links first/, flash[:alert])
    post account_profile_links_path(account), params: { destination_url: "https://shop.example.com/game" }
    link = TrackedLink.sole
    assert_equal [nil, account.id], [link.post_target_id, link.social_account_id]

    target = new_target(body: "Out now https://shop.example.com/game")
    get edit_post_path(target.post, target: target.id)
    assert_select ".link-hint code", link.short_url

    get "/r/#{link.code}", headers: BROWSER
    assert_response :found
    delete account_profile_link_path(account, link)
    get "/r/#{link.code}", headers: BROWSER
    assert_response :gone
    assert_equal 1, link.link_clicks.count, "clicks already counted are kept"
  end
end

#
# ============================================================================
# GLOSSARY: TrackedLinksTest
# ============================================================================
#
# TrackedLinksTest (this file)
#   BROWSER
#   link_for(text)
#   code_in(text)
#   test "approved destinations become this target's short link; other links stay as typed"
#   test "captions that are not clickable, and servers with tracking off, keep the text"
#   test "a browser click is logged as human and redirected with UTM tags, without cookies or IP addresses"
#   test "preview fetchers and non-browser requests are bots; HEAD and unknown codes are not logged"
#   test "a burst of distinct visitors right after publishing is classified as bots"
#   test "visitor digests change every day and old secrets and raw clicks are deleted"
#   test "owners manage the approved sites"
#   test "turning Track clicks off for one copy keeps its original link (11-1)"
#   test "profile links: added on the Accounts page, hinted in the composer, removed links answer 410 (11-1)"
#   (private)
#   LinkClickDaily_values(link_id)

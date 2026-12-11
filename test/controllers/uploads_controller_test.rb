# frozen_string_literal: true

require "test_helper"

# Chunked uploads (design specifications/02, Chunked upload protocol; 05 UI
# acceptance scenario 9: resume without re-sending stored chunks).
class UploadsControllerTest < ActionDispatch::IntegrationTest
  CHUNK = 2_097_152 # media_chunk_bytes default

  setup do
    sign_in_as users(:bob)
    @bytes = Random.bytes((CHUNK * 2) + 1000)
  end

  def start(size: @bytes.bytesize, workspace: workspaces(:studio))
    post uploads_path, params: { workspace_id: workspace.id, byte_size: size, content_type: "image/png",
                                 filename: "../../photo.png" }, as: :json
    response.parsed_body
  end

  def put_chunk(id, seq, data)
    put chunk_upload_path(id, sequence: seq), params: data, headers: { "Content-Type" => "application/octet-stream" }
  end

  def slice(seq) = @bytes.byteslice(seq * CHUNK, CHUNK)

  test "uploads in chunks, resumes from what is stored and queues validation" do
    session = start
    assert_response :created
    assert_equal [CHUNK, 3], session.values_at("chunk_size", "expected_chunks")
    asset = MediaAsset.find(session["asset_id"])
    assert_equal ["uploading", "photo.png", users(:bob)], [asset.state, asset.original_filename, asset.uploader]

    put_chunk(session["id"], 2, slice(2))
    assert_response :created
    put_chunk(session["id"], 0, slice(0))
    get upload_path(session["id"]), as: :json
    assert_equal [0, 2], response.parsed_body["received"]

    post complete_upload_path(session["id"]), as: :json
    assert_response :conflict

    put_chunk(session["id"], 1, slice(1))
    post complete_upload_path(session["id"]), as: :json
    assert_response :success
    asset.reload
    assert_equal "validating", asset.state
    assert_equal Digest::SHA256.digest(@bytes), asset.sha256
    assert_equal "metadata", asset.processing_requests.sole.operation
    assert_equal @bytes, stored_bytes(asset)
  end

  test "an identical chunk is a no-op; different bytes or a wrong size are refused" do
    session = start
    put_chunk(session["id"], 0, slice(0))
    put_chunk(session["id"], 0, slice(0))
    assert_response :no_content
    put_chunk(session["id"], 0, slice(1))
    assert_response :conflict
    put_chunk(session["id"], 1, slice(1).byteslice(0, 100))
    assert_response :bad_request
    put_chunk(session["id"], 3, slice(0))
    assert_response :not_found
  end

  test "limits: file size, open uploads per user, roles and other users' sessions" do
    start(size: SignalCraft.settings.max_upload_bytes + 1)
    assert_response :content_too_large

    first = start
    start
    start
    assert_response :too_many_requests

    sign_in_as users(:alice)
    get upload_path(first["id"]), as: :json
    assert_response :not_found

    sign_in_as users(:bob)
    memberships(:bob_studio).update!(role: "viewer")
    start
    assert_response :forbidden
  end

  test "the browser can recover a lost completion response without writing chunks again" do
    session = start(size: 4)
    id = session.fetch("id")
    put_chunk(id, 0, "data")
    post complete_upload_path(id), as: :json
    assert_response :ok

    get upload_path(id), as: :json
    assert_equal [true, []], response.parsed_body.values_at("completed", "received")
    assert_no_difference "MediaChunk.count" do
      put_chunk(id, 0, "data")
      assert_response :conflict
    end
    assert_no_difference "ProcessingRequest.count" do
      post complete_upload_path(id), as: :json
      assert_response :ok
      assert_equal session["asset_id"], response.parsed_body["asset_id"]
    end
  end

  test "abandoned uploads expire with their chunks" do
    session = start
    put_chunk(session["id"], 0, slice(0))
    travel 25.hours do
      assert_equal 1, Media::Uploads.expire!
    end
    assert_nil MediaAsset.find_by(id: session["asset_id"])
    assert_equal 0, MediaChunk.where(media_asset_id: session["asset_id"]).count
  end
end

#
# ============================================================================
# GLOSSARY: UploadsControllerTest
# ============================================================================
#
# UploadsControllerTest (this file)
#   CHUNK
#   start(size:, workspace:)
#   put_chunk(id, seq, data)
#   slice(seq)
#   test "uploads in chunks, resumes from what is stored and queues validation"
#   test "an identical chunk is a no-op; different bytes or a wrong size are refused"
#   test "limits: file size, open uploads per user, roles and other users' sessions"
#   test "the browser can recover a lost completion response without writing chunks again"
#   test "abandoned uploads expire with their chunks"

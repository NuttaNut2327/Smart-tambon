# Two organizations whose areas overlap, plus one Gunpai node. @admin and @staff share an organization.
# @outsider administers another organization, but its access area also covers @subdistrict.
module GunpaiFixtures
  def create_gunpai_world
    GunpaiNode.create_indexes
    CameraAlert.create_indexes
    CctvCamera.create_indexes
    @gunpai_province = Province.create!(code: "G95", name_th: "จังหวัดทดสอบกล้อง")
    @subdistrict = gunpai_subdistrict("G9501", "ตำบลกล้องหนึ่ง", 100.0)
    @other_subdistrict = gunpai_subdistrict("G9502", "ตำบลกล้องสอง", 101.0)
    @admin = gunpai_user("gunpai_admin", :subdistrict_admin, @subdistrict)
    @staff = gunpai_user("gunpai_staff", :subdistrict_user, @subdistrict)
    @outsider = gunpai_user("gunpai_outsider", :subdistrict_admin, @other_subdistrict)
    @outsider.create_access_area!(name: "พื้นที่ซ้อนกัน", source: "subdistricts", boundary: @subdistrict.boundary,
                                  organization_type: "subdistrict_administrative_organization",
                                  subdistrict_ids: [@subdistrict.id, @other_subdistrict.id])
    @system_admin = gunpai_user("gunpai_system_admin", :system_admin, nil)
    @node = GunpaiNode.create!(name: "โหนดทดสอบ", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id)
    @token = @node.issue_token!
  end

  def destroy_gunpai_world
    [CameraAlert, Incident, LibraryImage].each(&:delete_all)
    CctvCamera.delete_all
    GunpaiNode.delete_all
    User.where("username LIKE ?", "gunpai\\_%").destroy_all
    @gunpai_province&.destroy
  end

  # One entry of a heartbeat's camera list. The position is inside @subdistrict.
  def reported_camera(**overrides)
    { "camera_id" => "676800000000000000000001", "station_code" => "C000102", "camera_name" => "cam1",
      "title" => "ประตูโรงสูบน้ำ", "latitude" => 14.05, "longitude" => 100.05 }.merge(overrides.stringify_keys)
  end

  def create_cctv_camera(**attributes)
    CctvCamera.create!(user_id: @staff.id, name: "กล้องเดิม", stream_url: "https://example.com/cam.m3u8",
                       latitude: 14.05, longitude: 100.05, **attributes)
  end

  def create_alert(node: @node, **attributes)
    CameraAlert.create!({ node_id: node.id, organization_key: node.organization_key, event_id: SecureRandom.hex(8), camera_name: "cam1",
                          message: "พบคน", level: "warning", occurred_at: 1.minute.ago, received_at: Time.current }.merge(attributes))
  end

  # Needs ObjectStoreStub. Returns the attributes of an alert whose picture is stored.
  def stored_picture(data: "original")
    base = "camera_alerts/#{@node.id}/#{SecureRandom.hex(4)}"
    @stored_objects.merge!("#{base}.jpg" => data, "#{base}_thumb.webp" => "small")
    { image_key: "#{base}.jpg", thumbnail_key: "#{base}_thumb.webp" }
  end

  def real_jpeg(width: 64)
    require "vips"
    Vips::Image.black(width, 36, bands: 3).add([40, 120, 80]).cast(:uchar).jpegsave_buffer
  end

  private

  def gunpai_user(username, role, subdistrict)
    User.create!(username:, password: "Password123!", role:, subdistrict:)
  end

  def gunpai_subdistrict(code, name, longitude)
    factory = RGeo::Cartesian.preferred_factory(srid: 4326)
    points = [[longitude, 14.0], [longitude + 0.1, 14.0], [longitude + 0.1, 14.1],
              [longitude, 14.1], [longitude, 14.0]].map { |lon, lat| factory.point(lon, lat) }
    boundary = factory.multi_polygon([factory.polygon(factory.linear_ring(points))])
    @gunpai_province.subdistricts.create!(code:, name_th: name, boundary:)
  end
end

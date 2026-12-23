# Two organizations whose areas overlap, plus one Gunpai node. @admin and @staff share an organization.
# @outsider administers another organization, but its access area also covers @subdistrict.
module GunpaiFixtures
  def create_gunpai_world
    GunpaiNode.create_indexes
    CameraAlert.create_indexes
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
    CameraAlert.delete_all
    GunpaiNode.delete_all
    User.where("username LIKE ?", "gunpai\\_%").destroy_all
    @gunpai_province&.destroy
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

# Province, two subdistricts and users for finance tests: admin + staff share a subdistrict,
# other_admin belongs to a different one, system_admin sits outside both.
module FinanceFixtures
  def finance_org
    @finance_province = Province.create!(code: "A96", name_th: "จังหวัดทดสอบการเงิน")
    first = finance_subdistrict("A9601", "ตำบลการเงินหนึ่ง", 102.0)
    second = finance_subdistrict("A9602", "ตำบลการเงินสอง", 103.0)
    {
      admin: User.create!(username: "fin_admin", password: "Password123!", role: :subdistrict_admin, subdistrict: first),
      staff: User.create!(username: "fin_staff", password: "Password123!", role: :subdistrict_user, subdistrict: first),
      other_admin: User.create!(username: "fin_other_admin", password: "Password123!", role: :subdistrict_admin, subdistrict: second),
      system_admin: User.create!(username: "fin_system_admin", password: "Password123!", role: :system_admin)
    }
  end

  def cleanup_finance_org(users)
    users&.each_value(&:destroy)
    @finance_province&.subdistricts&.destroy_all
    @finance_province&.destroy
  end

  private

  def finance_subdistrict(code, name, longitude)
    factory = RGeo::Cartesian.preferred_factory(srid: 4326)
    points = [[longitude, 14.0], [longitude + 0.1, 14.0], [longitude + 0.1, 14.1],
              [longitude, 14.1], [longitude, 14.0]].map { |lon, lat| factory.point(lon, lat) }
    boundary = factory.multi_polygon([factory.polygon(factory.linear_ring(points))])
    @finance_province.subdistricts.create!(code: code, name_th: name, boundary: boundary)
  end
end

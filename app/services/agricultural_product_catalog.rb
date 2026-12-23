class AgriculturalProductCatalog
  PRODUCTS = {
    "กระบือ" => { unit: "บาท/ตัว", prefixes: ["กระบือ"] },
    "กุ้งขาว" => { unit: "บาท/กก.", prefixes: ["กุ้งขาว"] },
    "ข้าวเปลือก" => { unit: "บาท/ตัน", prefixes: ["ข้าวเปลือก"] },
    "ข้าวโพด" => { unit: "บาท/กก.", prefixes: ["ข้าวโพด"] },
    "ถั่วเหลือง" => { unit: "บาท/กก.", prefixes: ["ถั่วเหลือง"] },
    "น้ำยางสด" => { unit: "บาท/กก.", prefixes: ["น้ำยางสด"] },
    "ปาล์มน้ำมัน" => { unit: "บาท/กก.", prefixes: ["ผลปาล์มน้ำมัน"] },
    "พริกไทย" => { unit: "บาท/กก.", prefixes: ["พริกไทย"] },
    "มะพร้าวแห้ง" => { unit: "บาท/ร้อยผล", prefixes: ["มะพร้าวแห้ง"] },
    "มันสำปะหลัง" => { unit: "บาท/กก.", prefixes: ["มันสำปะหลังสด"] },
    "มันเส้น" => { unit: "บาท/กก.", prefixes: ["มันเส้น"] },
    "ยางก้อน" => { unit: "บาท/กก.", prefixes: ["ยางก้อน"] },
    "ยางแผ่นดิบ" => { unit: "บาท/กก.", prefixes: ["ยางแผ่นดิบ"] },
    "ลำไย" => { unit: "บาท/กก.", prefixes: ["ลำไยสด"] },
    "สับปะรด" => { unit: "บาท/กก.", prefixes: ["สับปะรด"] },
    "สุกร" => { unit: "บาท/กก.", prefixes: ["สุกรมีชีวิต"] },
    "โค" => { unit: "บาท/ตัว", prefixes: ["โคพันธุ์"] },
    "ไก่เนื้อ" => { unit: "บาท/กก.", prefixes: ["ไก่รุ่นพันธุ์เนื้อ", "ไก่รุ่นพันธุ์พื้นเมือง"] }
  }.freeze

  PRICE_UNITS = ["บาท/กก.", "บาท/ตัน", "บาท/ตัว", "บาท/ร้อยผล", "บาท/ร้อยฟอง"].freeze
  YIELD_UNITS = {
    "บาท/กก." => "กก./ไร่", "บาท/ตัน" => "ตัน/ไร่",
    "บาท/ตัว" => "ตัว/แปลง", "บาท/ร้อยผล" => "ร้อยผล/ไร่",
    "บาท/ร้อยฟอง" => "ร้อยฟอง/ไร่"
  }.freeze

  def self.price_unit_for(crop)
    PRODUCTS.dig(crop.to_s, :unit)
  end

  def self.yield_unit_for(price_unit, animal: false)
    unit = YIELD_UNITS[price_unit]
    animal && unit ? unit.sub("/ไร่", "/กิจกรรม").sub("/แปลง", "/กิจกรรม") : unit
  end

  def self.matches?(crop, product_name)
    config = PRODUCTS[crop.to_s]
    return config[:prefixes].any? { |prefix| product_name.start_with?(prefix) } if config

    name = crop.to_s.strip
    name.present? && (product_name == name || product_name.start_with?("#{name} "))
  end
end

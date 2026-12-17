class TaxSignImageAnalysisService
  class Error < StandardError; end

  def self.call(upload)
    TaxPhotoUploadService.validate!([upload])
    provider = AiProvider.default_for_chat
    raise Error, "ยังไม่ได้ตั้งค่าผู้ให้บริการ AI" unless provider

    llm = Ai::Llm.for(provider)
    image = { data: upload.read, media_type: ImageLibrary.content_type_for(upload) }
    response = llm.chat(system: "คุณช่วยจัดประเภทป้ายสำหรับภาษีป้ายไทย ตอบเฉพาะ JSON ห้ามเดาขนาดจริงหากไม่มีวัตถุอ้างอิงมาตราส่วน", tools: [],
      messages: [llm.image_message("วิเคราะห์ป้ายในภาพ เลือก kind เป็น thai (อักษรไทยทั้งหมด), mixed (อักษรไทยปนต่างประเทศหรือภาพ), หรือ foreign (ไม่มีอักษรไทย หรืออักษรไทยอยู่ใต้ตัวอักษรต่างประเทศ) และ width_cm, height_cm เป็นตัวเลขเซนติเมตรเฉพาะเมื่อมีมาตราส่วนชัดเจน มิฉะนั้นเป็น null ตอบ JSON {\"kind\":...,\"width_cm\":...,\"height_cm\":...,\"note\":...}", [image])])
    data = JSON.parse(response.text[/\{.*\}/m] || "{}")
    raise Error, "AI ไม่สามารถระบุประเภทป้ายจากภาพนี้" unless TaxRecord::SIGN_KINDS.key?(data["kind"])

    { kind: data["kind"], width_cm: positive_number(data["width_cm"]), height_cm: positive_number(data["height_cm"]), note: data["note"].to_s.first(200) }
  rescue JSON::ParserError
    raise Error, "AI ตอบกลับในรูปแบบที่อ่านไม่ได้ กรุณากรอกข้อมูลด้วยตนเอง"
  ensure
    upload.rewind if upload.respond_to?(:rewind)
  end

  def self.positive_number(value)
    number = Float(value, exception: false)
    number if number&.positive?
  end
  private_class_method :positive_number
end

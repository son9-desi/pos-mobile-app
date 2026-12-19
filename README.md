# ระบบ POS มือถือ (Flutter + GitHub Actions Build APK)

โปรเจคนี้เป็นแอปขายหน้าร้าน (POS) สำหรับมือถือ Android ที่พร้อมอัปโหลดขึ้น GitHub และบิ้วไฟล์ `.apk` อัตโนมัติด้วย GitHub Actions โดยไม่ต้องติดตั้ง Android Studio บนเครื่อง

## ฟีเจอร์ในแอป
- **ขายหน้าร้าน (POS):** แยกหมวดหมู่สินค้า ค้นหาสินค้า แตะเพิ่มลงตะกร้า ปรับจำนวน ลดราคา คำนวณยอดสุทธิ
- **ชำระเงิน:** รองรับเงินสด (ปุ่มรับเงินด่วน + คำนวณเงินทอนอัตโนมัติ) และโอน/พร้อมเพย์
- **ใบเสร็จ & ประวัติบิล:** ดูรายการขายย้อนหลังและเปิดดูใบเสร็จได้
- **จัดการสินค้า:** เพิ่ม / แก้ไข / ลบสินค้า ราคาขาย ต้นทุน และสต็อก
- **สรุปยอดขาย:** ดูยอดขายรวม จำนวนบิล กำไรเบื้องต้น และยอดแยกตามช่องทางชำระเงิน
- **บันทึกข้อมูลในเครื่อง:** ใช้ `shared_preferences` เก็บสินค้าและประวัติการขายไว้ในเครื่องอัตโนมัติ

## วิธีเชื่อมโปรเจคเข้ากับ GitHub ด้วยอีเมลของคุณ

1. สร้าง Repository ใหม่บน [GitHub](https://github.com/new) (เข้าสู่ระบบด้วยอีเมลของคุณ) เช่น `pos-mobile-app`
2. แตกไฟล์ `pos-mobile-flutter-github.zip` ลงในเครื่อง
3. เปิด Terminal/Command Prompt ในโฟลเดอร์โปรเจค แล้วรันคำสั่งต่อไปนี้ (เปลี่ยนอีเมลและ URL เป็นของคุณ):

```bash
git init
git config user.name "Your Name"
git config user.email "your-email@example.com"
git add .
git commit -m "Initial POS mobile app"
git branch -M main
git remote add origin https://github.com/<USERNAME>/<REPO_NAME>.git
git push -u origin main
```

> **หมายเหตุ:** หากไม่สะดวกใช้คำสั่ง Git สามารถกดปุ่ม **Add file > Upload files** บนหน้า GitHub Repository แล้วลากไฟล์ทั้งหมด (รวมโฟลเดอร์ `.github` และ `lib`) ขึ้นไปได้เลย

## วิธีดาวน์โหลดไฟล์ `.apk`

1. เมื่อ Push โค้ดขึ้นสาขา `main` แล้ว ให้ไปที่แท็บ **Actions** บน GitHub
2. รอ workflow ชื่อ **Build Android APK** ทำงานจนขึ้นเครื่องหมายถูกสีเขียว (ประมาณ 3–6 นาที)
3. คลิกเข้าไปในรอบที่บิ้วเสร็จ เลื่อนลงมาที่หัวข้อ **Artifacts** แล้วคลิกดาวน์โหลด **`pos-mobile-apk`**
4. แตกไฟล์ `.zip` ที่โหลดมาจะได้ไฟล์ `pos-mobile-release.apk` นำไปติดตั้งบนมือถือ Android ได้ทันที

> หากต้องการรันบิ้วใหม่เองโดยไม่ต้องแก้โค้ด ให้ไปที่ **Actions > Build Android APK > Run workflow**

# ระบบ POS มือถือ (Flutter + GitHub Actions Auto-Update)

โปรเจคนี้เป็นแอปขายหน้าร้าน (POS) สำหรับมือถือ Android ที่บิ้ว `.apk` อัตโนมัติ ขยับเลขเวอร์ชันอัตโนมัติ ปล่อย **GitHub Release** และมีระบบ **เช็กอัปเดตในตัวแอป** เรียบร้อยแล้ว

## ฟีเจอร์ที่เพิ่มเข้ามาในเวอร์ชันนี้
- **ขยับเลขเวอร์ชันอัตโนมัติ:** ทุกครั้งที่ push โค้ดขึ้น `main` ระบบจะสร้างเวอร์ชัน `1.0.<run_number>` ให้ทันที
- **ปล่อย GitHub Release อัตโนมัติ:** แนบไฟล์ `pos-mobile-release.apk` ไว้ที่หน้า Releases เพื่อให้อุปกรณ์อื่นดาวน์โหลดได้ตรงๆ
- **เช็กอัปเดตในแอปอัตโนมัติ:** เปิดแอปแล้วจะเช็ก `https://api.github.com/repos/son9-desi/pos-mobile-app/releases/latest` (และกดปุ่มอัปเดตมุมขวาบนเพื่อเช็กเองได้ตลอดเวลา)
- **รองรับ Keystore Secrets:** หากตั้งค่า Secrets บน GitHub แอปเวอร์ชันใหม่จะติดตั้งทับเวอร์ชันเดิมได้โดยข้อมูลไม่หาย

## วิธีอัปเดตไฟล์เข้า GitHub (`son9-desi/pos-mobile-app`)

นำ 3 ไฟล์นี้ไปแทนที่ไฟล์เดิมใน Repository ของคุณ:
1. `pubspec.yaml`
2. `lib/main.dart`
3. `.github/workflows/build-apk.yml`

เมื่อ Commit เสร็จแล้ว GitHub Actions จะเริ่มบิ้วและสร้าง Release ใหม่ให้โดยอัตโนมัติ

## (แนะนำ) ตั้งค่า Keystore เพื่อให้ติดตั้งทับแอปเดิมได้โดยข้อมูลไม่หาย

รันคำสั่งนี้ในเครื่องที่มี Java (ครั้งเดียว):
```bash
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

แปลงไฟล์เป็นข้อความ Base64 (Windows PowerShell):
```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks")) | Set-Clipboard
```

จากนั้นไปที่ **GitHub > Settings > Secrets and variables > Actions > New repository secret** แล้วเพิ่ม 4 ค่า:
- `KEYSTORE_BASE64` = ข้อความ Base64 ที่คัดลอกมา
- `KEYSTORE_PASSWORD` = รหัสผ่าน keystore
- `KEY_ALIAS` = `upload`
- `KEY_PASSWORD` = รหัสผ่าน key

> **หมายเหตุ:** หากยังไม่ตั้ง Secrets นี้ ระบบก็ยังบิ้ว `.apk` ได้ปกติทุกครั้งครับ

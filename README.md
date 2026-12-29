# Aurora Chat

แอปแชทแบบ realtime: แอป **Flutter**, backend **Go**, ฐานข้อมูล **MongoDB**

```
FlutterChatApp/
├── app/              ← Flutter app (ตัวใหม่) — ดีไซน์ดู app/DESIGN.md
├── backend/          ← Go API + WebSocket
└── docker-compose.yml
```

## รันแบบเร็ว

ครั้งแรกต้องสร้าง `JWT_SECRET` ก่อน (backend จะไม่ยอมรันถ้าไม่มี หรือสั้นกว่า 32 ตัวอักษร) โดยสร้างไฟล์ `.env` ไว้ที่ root ของ repo:

```bash
echo "JWT_SECRET=$(openssl rand -hex 32)" > .env
```

บน Windows PowerShell:

```powershell
"JWT_SECRET=$([guid]::NewGuid().ToString('N'))$([guid]::NewGuid().ToString('N'))" | Out-File .env -Encoding ascii
```

จากนั้น:

```bash
# 1) Mongo + backend ผ่าน Docker
docker compose up -d --build        # backend → http://localhost:8088, mongo → localhost:27027

# หรือรัน backend เองด้วย Go (ต้องเปิด mongo ไว้ก่อน)
docker compose up -d mongo
export JWT_SECRET=...               # PowerShell: $env:JWT_SECRET = "..." (backend ไม่ได้อ่าน .env เอง)
cd backend && go run .              # ค่าเริ่มต้น PORT=8088, MONGO_URI=mongodb://localhost:27027

# 2) แอป
cd app
flutter pub get
flutter run -d chrome               # หรือ windows / emulator android / iOS
```

- Android emulator ใช้ `10.0.2.2:8088` ให้อัตโนมัติ
- ถ้ารันบนมือถือจริง ให้ชี้ไปที่ IP ของเครื่อง: `flutter run --dart-define=API_URL=http://192.168.x.x:8088`
- ถ้าจะทดสอบแชท ให้เปิดสองหน้าต่าง (เช่น Chrome + Windows) แล้วสมัครสองบัญชี

## Environment ของ backend

| ตัวแปร       | ค่าเริ่มต้น                  |
|--------------|------------------------------|
| `PORT`       | `8088`                       |
| `MONGO_URI`  | `mongodb://localhost:27027`  |
| `MONGO_DB`   | `chatapp`                    |
| `JWT_SECRET` | ไม่มี ต้องตั้งเอง อย่างน้อย 32 ตัวอักษร |

## API

REST (ทุก endpoint ยกเว้น auth ต้องส่ง `Authorization: Bearer <token>`)

| Method | Path | หมายเหตุ |
|---|---|---|
| POST | `/api/auth/register` | `{name, email, password}` → `{token, user}` |
| POST | `/api/auth/login` | `{email, password}` → `{token, user}` ผิดเกิน 10 ครั้งใน 15 นาที → 429 |
| GET | `/api/me` | |
| PATCH | `/api/me` | `{name?, bio?}` แก้โปรไฟล์ (bio ≤ 140 ตัวอักษร) แล้วส่ง `user.updated` ให้คนที่มีแชทร่วมกัน |
| POST | `/api/me/password` | `{current, next}` เปลี่ยนรหัสผ่าน (รหัสเดิมผิด → 403) |
| GET | `/api/users?q=` | ค้นด้วยบางส่วนของชื่อ (2 ตัวขึ้นไป) หรืออีเมลเต็ม; ไม่ใส่ `q` จะได้เฉพาะคนที่มีแชทร่วมกัน ไม่ส่งอีเมลของคนอื่น |
| GET | `/api/conversations` | รายการแชท + ข้อความล่าสุด + unread |
| POST | `/api/conversations` | `{userId}` → เปิด/สร้างห้อง 1:1 |
| GET | `/api/conversations/{id}/messages?before=&limit=` | ประวัติข้อความ (แบ่งหน้าด้วย id) |
| POST | `/api/conversations/{id}/messages` | `{text, clientId?}` (ใช้ตอน socket หลุด) |
| POST | `/api/conversations/{id}/read` | อ่านแล้ว |
| POST | `/api/groups` | `{name, userIds}` สร้างกลุ่ม (สูงสุด 50 คน) |
| POST | `/api/invites/preview` | `{code}` → `{name, members, joined}` ดูก่อนเข้ากลุ่ม |
| POST | `/api/invites/join` | `{code}` เข้ากลุ่ม (อ่านข้อความเก่าได้) |
| POST | `/api/conversations/{id}/invite` | เปลี่ยนรหัสเชิญ (เจ้าของกลุ่มเท่านั้น) |
| DELETE | `/api/conversations/{id}/members/{userId}` | ออกจากกลุ่มเอง หรือเจ้าของเอาคนออก (รหัสเชิญเดิมใช้ไม่ได้ทันที) |

WebSocket: `GET /ws?token=<jwt>`

- client → server: `message.send {conversationId, text, clientId}`, `typing {conversationId}`, `read {conversationId}`
- server → client: `message.new {message, clientId}`, `typing`, `read {userId, at}`, `presence {userId, online, lastSeen}`, `user.updated {user}`, `conversation.updated {conversationId}` (ให้โหลดรายการแชทใหม่), `conversation.removed {conversationId}`, `error`

## ทดสอบ

```bash
cd backend
go test ./...                         # unit test ไม่ต้องรัน server
go test -tags e2e -run TestE2E -v .   # ต้องรัน server ไว้ก่อน (E2E_URL ใช้ override URL ได้)
```

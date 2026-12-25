# Aurora Chat

แอปแชทแบบ realtime: แอป **Flutter**, backend **Go**, ฐานข้อมูล **MongoDB**

```
FlutterChatApp/
├── app/              ← Flutter app (ตัวใหม่) — ดีไซน์ดู app/DESIGN.md
├── backend/          ← Go API + WebSocket
└── docker-compose.yml
```

## รันแบบเร็ว

```bash
# 1) Mongo + backend ผ่าน Docker
docker compose up -d --build        # backend → http://localhost:8088, mongo → localhost:27027

# หรือรัน backend เองด้วย Go (ต้องเปิด mongo ไว้ก่อน)
docker compose up -d mongo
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
| `JWT_SECRET` | dev secret (ต้องตั้งเองก่อนขึ้น production) |

## API

REST (ทุก endpoint ยกเว้น auth ต้องส่ง `Authorization: Bearer <token>`)

| Method | Path | หมายเหตุ |
|---|---|---|
| POST | `/api/auth/register` | `{name, email, password}` → `{token, user}` |
| POST | `/api/auth/login` | `{email, password}` → `{token, user}` |
| GET | `/api/me` | |
| PATCH | `/api/me` | `{name?, bio?}` แก้โปรไฟล์ (bio ≤ 140 ตัวอักษร) แล้ว broadcast `user.updated` |
| POST | `/api/me/password` | `{current, next}` เปลี่ยนรหัสผ่าน (รหัสเดิมผิด → 403) |
| GET | `/api/users?q=` | ค้นหาผู้ใช้ (ไม่รวมตัวเอง) |
| GET | `/api/conversations` | รายการแชท + ข้อความล่าสุด + unread |
| POST | `/api/conversations` | `{userId}` → เปิด/สร้างห้อง 1:1 |
| GET | `/api/conversations/{id}/messages?before=&limit=` | ประวัติข้อความ (แบ่งหน้าด้วย id) |
| POST | `/api/conversations/{id}/messages` | `{text, clientId?}` (ใช้ตอน socket หลุด) |
| POST | `/api/conversations/{id}/read` | อ่านแล้ว |

WebSocket: `GET /ws?token=<jwt>`

- client → server: `message.send {conversationId, text, clientId}`, `typing {conversationId}`, `read {conversationId}`
- server → client: `message.new {message, clientId}`, `typing`, `read {userId, at}`, `presence {userId, online, lastSeen}`, `user.updated {user}`, `error`

## ทดสอบ

```bash
cd backend
go test -tags e2e -run TestE2E -v .   # ต้องรัน server ไว้ก่อน (E2E_URL ใช้ override URL ได้)
```

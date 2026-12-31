# Aurora Chat

แอปแชทแบบ realtime: แอป **Flutter**, backend **Go**, ฐานข้อมูล **MongoDB**

```
FlutterChatApp/
├── app/              ← Flutter app (ตัวใหม่) — ดีไซน์ดู app/DESIGN.md
├── backend/          ← Go API + WebSocket
└── docker-compose.yml
```

## ฟีเจอร์หลัก

- แชท 1:1 และกลุ่ม (สูงสุด 50 คน) แบบ realtime: typing, อ่านแล้ว, online/last seen, แก้ไข/ลบข้อความ, ตอบกลับข้อความ, reaction
- Markdown, code block มี syntax highlight และ diff, slash command (`/help`, `/theme` และอื่น ๆ)
- `Ctrl+K` (macOS: `⌘K`) ในห้องแชท เปิด command palette: slash command, กระโดดไปแชทอื่น, แก้ข้อความล่าสุด, react, สลับธีม
- ธีม: เลือกโหมด system / light / dark และ palette `devchat`, `dracula`, `solarized`, `matrix` ได้ที่ Profile → `// appearance` (จำค่าไว้ในเครื่อง)
- Webhook ส่งข้อความเข้ากลุ่มจาก CI หรือ script
- ออกจากระบบทุกเครื่อง (logout-all) และเปลี่ยนรหัสผ่านแล้ว session อื่นหลุดทันที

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
                                    # compose ผูกพอร์ตกับ 127.0.0.1 เท่านั้น ถ้าจะเปิดให้เครื่องอื่นใช้ ให้วาง TLS proxy ไว้ด้านหน้า (ดู TRUSTED_PROXIES)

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
- ถ้ารันบนมือถือจริง ให้ต่อ Wi-Fi วงเดียวกับเครื่อง แล้วชี้ไปที่ IP ของเครื่อง: `flutter run --dart-define=API_URL=http://192.168.x.x:8088`
  ต้องรัน backend ด้วย `go run .` เพราะ backend ใน Docker รับเฉพาะจากเครื่องตัวเอง (`127.0.0.1`) และถ้า Windows Firewall ถาม ให้อนุญาต
- ถ้าจะทดสอบแชท ให้เปิดสองหน้าต่าง (เช่น Chrome + Windows) แล้วสมัครสองบัญชี

## Environment ของ backend

| ตัวแปร       | ค่าเริ่มต้น                  |
|--------------|------------------------------|
| `PORT`       | `8088`                       |
| `MONGO_URI`  | `mongodb://localhost:27027`  |
| `MONGO_DB`   | `chatapp`                    |
| `JWT_SECRET` | ไม่มี ต้องตั้งเอง อย่างน้อย 32 ตัวอักษร |
| `REGISTER_LIMIT_PER_HOUR` | `10` จำนวนการสมัครต่อ address ต่อชั่วโมง (ตอนรัน e2e ให้ตั้ง `1000`) |
| `TRUSTED_PROXIES` | ว่าง (ไม่เชื่อใคร ใช้ address ของ socket) รายการ CIDR หรือ IP คั่นด้วยจุลภาค ของ reverse proxy ด้านหน้า เช่น `172.16.0.0/12` เมื่อ request มาจาก proxy เหล่านี้ จะอ่าน IP ของ client จาก `X-Forwarded-For` โดยไล่จากขวาไปซ้ายและข้าม proxy ที่เชื่อถือ ถ้าไม่ตั้งค่านี้หลัง proxy ทุกคนจะใช้ rate limit ก้อนเดียวกัน ค่าผิดรูปแบบ backend จะไม่ยอมรัน (compose ส่งค่านี้ต่อจาก `.env` ให้แล้ว) |

## API

REST (ทุก endpoint ยกเว้น register/login และ webhook ต้องส่ง `Authorization: Bearer <token>`) ถ้าโดน rate limit จะได้ 429 พร้อม header `Retry-After` (วินาที)

| Method | Path | หมายเหตุ |
|---|---|---|
| POST | `/api/auth/register` | `{name, email, password}` → `{token, user}` รหัสผ่าน 8 ตัวอักษรถึง 72 byte สมัครได้ 10 ครั้งต่อ address ต่อชั่วโมง |
| POST | `/api/auth/login` | `{email, password}` → `{token, user}` ผิดเกิน 10 ครั้งใน 15 นาที → 429 |
| GET | `/api/me` | |
| PATCH | `/api/me` | `{name?, bio?}` แก้โปรไฟล์ (bio ≤ 140 ตัวอักษร) แล้วส่ง `user.updated` ให้คนที่มีแชทร่วมกัน |
| POST | `/api/me/password` | `{current, next}` → 200 `{token, user}` เปลี่ยนรหัสผ่าน (รหัสเดิมผิด → 403) session อื่นทั้งหมดหลุด ให้ใช้ token ใหม่ที่ได้กลับมาแทน |
| POST | `/api/auth/logout-all` | → 204 ออกจากระบบทุกเครื่อง รวมเครื่องนี้ (token เดิมทั้งหมดใช้ไม่ได้ และ socket ที่เปิดอยู่ปิดด้วย 4001) |
| POST | `/api/ws/ticket` | → `{ticket, expiresIn}` ticket ใช้ได้ครั้งเดียวภายใน 30 วินาที สำหรับเปิด `/ws` ขอได้ 20 ครั้งต่อนาทีต่อผู้ใช้ และค้างได้ไม่เกิน 5 ใบ |
| GET | `/api/users?q=` | ค้นด้วยบางส่วนของชื่อ (2 ตัวขึ้นไป) หรืออีเมลเต็ม; ไม่ใส่ `q` จะได้เฉพาะคนที่มีแชทร่วมกัน ไม่ส่งอีเมลของคนอื่น |
| GET | `/api/conversations` | รายการแชท + ข้อความล่าสุด + unread |
| POST | `/api/conversations` | `{userId}` → เปิด/สร้างห้อง 1:1 |
| GET | `/api/conversations/{id}/messages?before=&limit=` | ประวัติข้อความ (แบ่งหน้าด้วย id) |
| POST | `/api/conversations/{id}/messages` | `{text, clientId?, replyTo?}` (ใช้ตอน socket หลุด) นับรวมกับ `message.send` ทาง socket ส่ง `clientId` เดิมซ้ำจะได้ข้อความเดิมกลับมา ไม่เก็บซ้ำ (ยาวไม่เกิน 64 ตัวอักษร) |
| POST | `/api/conversations/{id}/read` | อ่านแล้ว นับรวมกับ `read` ทาง socket |
| POST | `/api/groups` | `{name, userIds}` สร้างกลุ่ม (สูงสุด 50 คน) |
| POST | `/api/invites/preview` | `{code}` → `{name, members, joined}` ดูก่อนเข้ากลุ่ม |
| POST | `/api/invites/join` | `{code}` เข้ากลุ่ม (อ่านข้อความเก่าได้) |
| POST | `/api/conversations/{id}/invite` | `{expiresInHours?}` (0–720, ไม่ใส่ = ไม่หมดอายุ) เปลี่ยนรหัสเชิญ (เจ้าของกลุ่มเท่านั้น) รหัสเปลี่ยนเองทุกครั้งที่มีคนออกหรือถูกเอาออก |
| DELETE | `/api/conversations/{id}/members/{userId}` | ออกจากกลุ่มเอง หรือเจ้าของเอาคนออก (รหัสเชิญเดิมใช้ไม่ได้ทันที) |
| GET / POST | `/api/conversations/{id}/webhooks` | ดูรายการ / สร้างด้วย `{name}` → `{id, name, path}` โดย `path` แสดงครั้งเดียว (เจ้าของกลุ่มเท่านั้น สูงสุด 10 ตัว) |
| DELETE | `/api/conversations/{id}/webhooks/{hookId}` | ลบ webhook |
| POST | `/api/hooks/{token}` | ส่งข้อความเข้าห้อง ไม่ต้องใช้ `Authorization` |

### Webhook: ส่งข้อความเข้าห้องจาก CI หรือ script

สร้างได้จากหน้า info ของกลุ่ม แล้วส่งข้อความด้วย:

```bash
curl -d "deploy เสร็จแล้ว" "$AURORA_WEBHOOK"
make test 2>&1 | tail -n 40 | curl --data-binary @- "$AURORA_WEBHOOK"
```

- รับข้อความธรรมดา, `{"text": "..."}` หรือ `{"content": "..."}` ยาวเกิน 4000 ตัวอักษรจะถูกตัด (JSON ต้องไม่เกิน 64 KB) ส่งได้ 30 ครั้งต่อนาทีต่อ webhook
- ใครมี URL ก็ส่งเข้าห้องได้ ให้เก็บเป็น secret ถ้าหลุดให้ลบแล้วสร้างใหม่

ตัวอย่าง GitHub Actions (เก็บ URL เต็มไว้ใน secret ชื่อ `AURORA_WEBHOOK` และ backend ต้องเข้าถึงได้จากอินเทอร์เน็ต):

```yaml
- name: Notify Aurora
  if: always()
  env:
    AURORA_WEBHOOK: ${{ secrets.AURORA_WEBHOOK }}
  run: curl -fsS -d "CI ${{ job.status }} · $GITHUB_REPOSITORY@${GITHUB_SHA::7}" "$AURORA_WEBHOOK"
```

WebSocket: `GET /ws?ticket=<ticket>` (ขอ ticket จาก `POST /api/ws/ticket` ก่อน ไม่รับ `?token=` แล้ว เพราะ URL ไปโผล่ใน log ของ proxy)

- client → server: `message.send {conversationId, text, clientId, replyTo?}`, `typing {conversationId}`, `read {conversationId}`
- server → client: `message.new {message, clientId}`, `typing`, `read {userId, at}`, `presence {userId, online, lastSeen}`, `user.updated {user}`, `conversation.updated {conversationId}` (ให้โหลดรายการแชทใหม่), `conversation.removed {conversationId}`, `error {error, code?, retryAfter?, clientId?}`
- `replyTo` ตอนส่งคือ id ของข้อความในห้องเดียวกัน ตอนรับเป็น `{id, senderId, botName?, text, deleted?}` ของต้นฉบับ ณ ตอนนั้น (ตัดที่ 200 ตัวอักษร และว่างเมื่อต้นฉบับถูกลบ) เมื่อต้นฉบับเปลี่ยน client อัปเดต quote เองจาก `message.updated`
- `error`: `code: "rate_limited"` พร้อม `retryAfter` (วินาที) เมื่อส่งเร็วเกิน; `clientId` ส่งกลับมาทุกครั้งที่ `message.send` ถูกปฏิเสธ (รวมถึงหาห้องไม่เจอ) เพื่อให้แอปเปลี่ยนข้อความที่ค้างเป็น "ส่งไม่สำเร็จ"
- Rate limit: ข้อความ 30 ต่อ 10 วินาทีต่อผู้ใช้ (รวม REST); `typing` 30 ต่อ 10 วินาทีต่อผู้ใช้ และ 10 ต่อ 10 วินาทีต่อห้อง; `read` 20 ต่อ 10 วินาทีต่อผู้ใช้ (รวม REST); แก้ ลบ และ react รวมกัน 30 ต่อ 10 วินาทีต่อผู้ใช้; ทุก frame รวมกัน 40 ต่อ 2 วินาทีต่อ socket; socket ได้ไม่เกิน 10 อันต่อผู้ใช้
- Close code: `1008` เกิน 10 socket ต่อผู้ใช้ หรือส่ง frame ต่อทั้งที่โดน rate limit ไปแล้วอีกหนึ่งรอบ; `1013` client รับ event ไม่ทัน หรือ server มีปัญหาชั่วคราว ให้ต่อใหม่แล้ว sync; `4001` session ถูกเพิกถอน (logout-all หรือเปลี่ยนรหัสผ่าน) ให้ออกจากระบบ

## ทดสอบ

```bash
cd backend
go test ./...                         # unit test ไม่ต้องรัน server
go test -tags e2e -run TestE2E -v .   # ต้องรัน server ไว้ก่อน (E2E_URL ใช้ override URL ได้) ด้วย REGISTER_LIMIT_PER_HOUR=1000
```

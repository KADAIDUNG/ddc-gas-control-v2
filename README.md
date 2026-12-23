# DDC GAS CONTROL v2 — Hệ thống 2 App (Đề nghị & Quản lý) + Bot Zalo

Hệ thống quản lý kho khí nâng cấp cho **Đại Dũng Shipyard · Vũng Tàu**, gồm 2 ứng dụng riêng biệt đồng bộ dữ liệu thời gian thực:

1. **App Đề nghị (`/de-nghi/`)**: Dành cho bộ phận sản xuất gửi yêu cầu cấp khí nhanh gồm 4 thông tin bắt buộc:
   - **Tên** (Người đề nghị / người nhận khí)
   - **Bộ phận**
   - **Loại khí**
   - **Số lượng**
2. **App Quản lý (`/quan-ly/`)**: Dành cho thủ kho quản lý tồn kho, duyệt đề nghị, giao nhận, nợ phiếu, báo cáo nhập–xuất–tồn và cấu hình Bot Zalo.
   - Khi bấm **Duyệt (Cấp)**: tự động trừ tồn kho, tạo phiếu giao nhận & nợ phiếu, đồng thời kích hoạt **Bot Zalo** báo lên **Group Zalo** gồm: *Người nhận khí, Bộ phận, Loại khí, Số lượng, Mã phiếu, Thời gian*.

## Chạy trực tiếp trên Windows (không cần cài Node/Python)
Nhấp đúp vào file `ChayUngDung.bat` hoặc chạy PowerShell:
```powershell
powershell -ExecutionPolicy Bypass -File .\server.ps1 -Port 8080
```
Sau đó mở trình duyệt:
- Cổng chọn ứng dụng: `http://localhost:8080/`
- App Đề nghị: `http://localhost:8080/de-nghi/`
- App Quản lý: `http://localhost:8080/quan-ly/`

## Kết nối Bot Zalo thật lên Group Zalo
Vào **App Quản lý → Báo cáo & Cấu hình → Cấu hình Bot Zalo thông báo Group** và chọn 1 trong 3 chế độ:
1. **Mô phỏng nội bộ** (mặc định): Xem ngay tin nhắn Bot Zalo hiển thị trực tiếp trong khung *Group Zalo — Nhật ký Bot* ở tab *Duyệt đề nghị*.
2. **Webhook / Cầu nối Bot Zalo (n8n, `zca-js`, server trung gian)**: Dán Webhook URL (và Bearer Token nếu có). Khi bấm **Duyệt (Cấp)**, hệ thống gửi `POST` JSON gồm `message`, `groupName`, và `data` (`requesterName`, `department`, `gasName`, `quantity`, `txId`, `requestId`).
3. **Zalo OA Official API (Group Messaging)**: Nhập `OA Access Token` và `Group ID`, hệ thống gọi trực tiếp `https://openapi.zalo.me/v3.0/oa/group/message`.

## Đưa lên Vercel
Thư mục đã có sẵn `vercel.json` và Serverless Function `api/zalo-notify.js`. Có thể đẩy lên GitHub và import trực tiếp vào Vercel.

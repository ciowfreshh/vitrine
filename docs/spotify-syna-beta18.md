# Spotify SYNA

Phiên bản hiển thị trong ứng dụng là **1.0.0 syna beta 1**. Mã nguồn dựa trên upstream `v1.0.0-beta.18`. Workflow nhận Spotify 9.1.90 hoặc 9.2.4 làm đầu vào. Bộ kiểm tra GitHub Actions dùng lời bài hát mô phỏng và không xác nhận tương thích trên iPhone.

## Thư viện lời bài hát

1. Mở **Tính năng nâng cao → Thư viện lời bài hát → Quét Bài hát đã thích**.
2. App lưu từng trang danh sách và tiến độ từng bài. Lần mở lại, app tiếp tục phần còn lại của cùng tài khoản. **Tạm dừng** cho phép bạn chủ động dừng và tiếp tục từ vị trí đã lưu.
3. Chọn bài cần dịch rồi chọn **Xuất mục đã chọn**. Một bài tạo một tệp JSON. Nhiều bài tạo một ZIP có `manifest.json` và `tracks/<trackId>.json`. Bộ chọn và tệp xuất chỉ gồm bài có lời, tên bài và tên nghệ sĩ.
4. Đưa tệp cho AI và yêu cầu chỉ thêm hoặc điền thuộc tính `translation` của từng dòng. Giữ nguyên `trackId`, tên tệp, `id`, `index`, `text`, `startMs` và `endMs`. Với ZIP, giữ nguyên `manifest.json` và cấu trúc thư mục.
5. Chọn **Nhập JSON hoặc ZIP**. Khi phát bài, bản dịch hiện bên dưới từng dòng gốc nếu nguồn lời đang phát khớp. Bạn luôn có thể xem cặp lời đã lưu trong **Lời của bài đang phát**. Tệp đã xuất từ Beta 17 vẫn dùng cùng định dạng và có thể nhập lại.

Ví dụ một dòng sau khi dịch.

```json
{
  "id": "0",
  "index": 0,
  "text": "A new day begins.",
  "startMs": 1250,
  "endMs": 3100,
  "translation": "Một ngày mới bắt đầu."
}
```

Trang **Giới thiệu bản mod** đọc phiên bản Spotify và thông tin ký từ ứng dụng. Khi có hồ sơ ký, trang hiển thị tên chứng chỉ hoặc nhóm ký và ngày hết hạn. Phần giấy phép giữ ghi công các dự án gốc.

Workflow đóng gói của nhánh SYNA nhận bản Spotify 9.1.90 hoặc 9.2.4 được cấp quyền để chỉnh sửa. Workflow kiểm tra ứng dụng đầu vào rồi lưu `Spotify_SYNA_Beta1.ipa` trong Artifacts của GitHub Actions.

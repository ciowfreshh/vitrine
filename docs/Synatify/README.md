# Synatify Remake R3

Bản R3 gộp các hạng mục từng dự kiến cho R3 và R4. Nền là Vitrine 1.0.0-beta.29, nhánh trước là Synatify Beta 29 R18 (Remake R2). Bản đóng gói dùng Spotify 9.2.10, mã bản dựng 921003040. Tài liệu Vitrine ở thư mục gốc mô tả nhiều phiên bản Spotify khác.

- Xem [tính năng và vị trí cài đặt](FEATURES.md), [thay đổi](CHANGELOG.md) và [các giới hạn](KNOWN_ISSUES.md).
- Trước khi cập nhật, mở Thư viện lời để xuất ZIP và xuất riêng thư viện lời cá nhân. Giữ cả hai tệp ở nơi an toàn, bên ngoài ứng dụng. Đừng gỡ bản cũ.
- Ký và cài đè bằng cùng tài khoản, cùng định danh ứng dụng sau khi ký và cùng cấu hình nhóm ứng dụng. Không xóa bản cũ để xử lý lỗi chữ ký. Kiểm tra trước một bài có bản dịch đã sửa khi ngoại tuyến.
- Để chuyển phiên làm việc, cung cấp đường dẫn đến nhánh và tài liệu này. Một cuộc trò chuyện khác cần quyền đọc kho. Không gửi tài khoản, khóa ký hay bản sao lời cá nhân lên kho.

## Dành cho người phát triển

Giữ bố cục trong [AGENTS.md](../../AGENTS.md) và đọc hướng dẫn Vitrine. Phiên bản hiện ở `Core/SGRelease.h`. Tên nội bộ R18 còn trong mã để giữ đường dẫn lưu và nhận dữ liệu cũ. Không đổi khóa chỉ để khớp tên hiển thị.

Nhánh `build/synatify-remake-r3-hf1-9.2.10` chạy công việc Synatify Remake R3 HF1 - Spotify 9.2.10 trong `.github/workflows/synatify-r18.yml`. Máy Mac kiểm tra mã với SDK, chạy kiểm thử và tạo các mô-đun arm64 được mã hóa cho bước đóng gói riêng. Kho không chứa IPA, khóa riêng hay dữ liệu người nghe. Bản phát hành khác cần chứng thư nhận do người đóng gói kiểm soát. Tệp mã hóa trên Actions không cài trực tiếp được.

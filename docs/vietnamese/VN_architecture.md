# HakuSpace hoạt động như thế nào?

Xem bản tiếng Anh: [Architecture](../architecture.md).

Đây là bản tóm tắt nhanh để bạn nắm được repo này có gì và tôi đưa mọi thứ vào máy bạn theo cách nào.

## Bố cục Repo

```text
hakuspace (root)
├── assets/                    # Tài nguyên bên ngoài, không copy vào máy bạn
├── docs/                      # Tài liệu hướng dẫn
├── nix/                       # Cấu hình NixOS (legacy)
├── scripts/                   # Các module con của bộ cài / cập nhật
│
├── install.sh                 # Cài đặt lần đầu
├── update.sh                  # Cập nhật hệ thống
├── link.sh                    # Nối symlink cho từng module lẻ
├── unlink.sh                  # Gỡ symlink an toàn
├── packages.sh                # Cài từng nhóm package
├── rollback.sh                # Khôi phục backup khi lỗi
├── doctor.sh                  # Kiểm tra sức khỏe cài đặt (chỉ đọc)
│
└── src/
    ├── core/                  # Script lõi của HakuSpace, deploy phẳng vào ~/.local/bin
    ├── home/                  # Bản mẫu thư mục home
    │   ├── .config/           # Cấu hình ~/.config (quickshell, hypr, niri, waybar, ...)
    │   ├── .local/            # Cấu hình và desktop entry cho ~/.local
    │   ├── .themes/           # Theme tùy chỉnh cho ~/.themes
    │   ├── Templates/         # File mẫu cho ~/Templates (Thunar)
    │   ├── .nanorc / .zshrc   # Dotfile ở thư mục gốc home
    │   └── hakucfg/           # Mẫu cấu hình cá nhân cho ~/hakucfg
    │
    └── packages/              # Danh sách package cần cài
```

Khi cài bộ giao diện (GTK, icon, cursor) bình thường, tôi chỉ clone mã nguồn vào thư mục tạm rồi build, kiểm tra, cài xong là xóa sạch (kể cả lúc lỗi hay bị ngắt). Nếu bạn tự code theme, bạn có thể trỏ thẳng tới repo trên máy qua `HAKU_CURSOR_SOURCE`, `HAKU_GTK_THEME_SOURCE`, `HAKU_ICON_THEME_SOURCE` (và bản Classic: `CASSETTK_SOURCE`, `CASSETTON_SOURCE`, `CASSETTSOR_SOURCE`); HakuSpace sẽ giữ nguyên repo đó cho bạn tự quản lý Git. Xem chi tiết tại [Cài đặt Visual](./VN_visual-setup.md). Riêng `hakuspace-archive` chỉ chứa wallpaper.

## Hai chế độ giao diện: `Hikai` & `Classic`

Tôi làm sẵn 2 chế độ shell để bạn đổi qua lại bất cứ lúc nào mà vẫn giữ màu sắc và thiết lập cá nhân:

- **Hikai (Quickshell):** Giao diện chính chạy trên Quickshell. Hoạt động đầy đủ trên Hyprland, Niri và MangoWM. Riêng LabWC tôi ưu tiên cho Classic; nếu bạn bật Hikai trên LabWC, shell vẫn chạy nhưng sẽ hiện nhắc nhỏ (không phải lỗi) khuyên về lại Classic. Xem [Hikai](hikai.md) để nắm nguyên tắc thiết kế.
- **Classic (Waybar + Rofi + SwayNC):** Bộ giao diện truyền thống đời đầu của HakuSpace, luôn có sẵn để bạn đổi gió hoặc quay về khi cần (mở menu đổi qua `backend_switcher.sh` hoặc chạy `haku_backend.sh --toggle`).

Để hai chế độ dùng chung tính năng mà không phải viết code hai lần, tôi chia `src/core/` thành 5 thư mục theo vai trò (khi cài vẫn link/copy phẳng vào `$HAKU_BIN_DIR`, mặc định `~/.local/bin`):
- **`classic/`**: Adapter cho Waybar/Rofi/SwayNC và script riêng của Classic.
- **`hikai/`**: Controller và store cài đặt riêng của Hikai (Quickshell).
- **`shared/`**: Phần xử lý dùng chung cho cả hai (`*_ctl.sh`, `*.py`), động cơ theme/wallpaper và các tiện ích desktop.
- **`facade/`**: Các lệnh gắn phím tắt quen thuộc (`record.sh`, `wallpaper_select.sh`, `statusbar_manager.sh`, ...) tự điều hướng theo shell bạn đang dùng.
- **`lib/`**: Thư viện dùng chung và schema cho state/cache (`haku_*.sh`, `haku_*.py`).

## Dotfiles được quản lý ra sao?

Tôi dùng cơ chế **Hybrid (Lai)**: bạn chọn **Deep Symlink** hoặc **Copy truyền thống**, không cần cài thêm Stow hay Git worktree.

- **`src/home/` (lớp BASE):** Cấu hình gốc của HakuSpace. Tùy cách cài bạn chọn, file ở đây được symlink (sửa là ăn thẳng vào repo) hoặc copy thật sang máy.
- **`~/.local/state/hakuspace/` (lớp động):** File sinh tự động lúc chạy như `theme/*`, `niri-animation.kdl`, và `dynamic/` lưu cấu hình màn hình cho Hyprland, Niri, MangoWM.
- **`~/hakucfg/` (lớp cá nhân — ưu tiên cao nhất):** Chỗ bạn ghi đè mọi thứ của riêng mình (`setting.sh`, `config/*`, `hikai/*`, và `wm/hyprland-custom.lua`, `wm/niri-custom.kdl`, `wm/mango-custom.conf`). Riêng MangoWM nạp `mango-display.conf` sau `mango-custom.conf` vì `monitor_rule` ăn theo dòng khớp đầu tiên. LabWC tự render từ `rc.xml.template` nên không có file trong `~/hakucfg/wm/`.

## Dùng bộ Dotfiles này kiểu gì?

### `install.sh` (Cài mới)
Dành cho lần cài đầu tiên trên Arch Linux (`yay`):
- **Phase 1 — Chọn cấu hình:** Hỏi bạn chọn Window Manager (Hyprland, Niri, Mango, Labwc) và kiểu cài (Symlink hay Copy).
- **Phase 2 — Cài package:** Kiểm tra `yay`, đọc danh sách trong `src/packages/` và cài gói cho các WM bạn chọn. (Nhánh NixOS chỉ kích hoạt khi có `nixos-rebuild`; hướng dẫn Fedora và NixOS hiện là bản cũ không còn bảo trì).
- **Phase 3 — Đưa file ra máy:** Tạo thư mục nền, link/copy config từ `src/home/.config/` và `src/core/`, copy một lần nhóm `ONCE_CONFIGS`, và tạo `~/hakucfg` từ mẫu nếu bạn chưa có.
- **Phase 4 — Hoàn thiện:** Cài bộ visual (`scripts/setup.sh setup`) và wallpaper (`scripts/assets.sh`) ở 2 bước riêng, tạo state, đồng bộ `~/hakucfg`, áp dụng mặc định desktop (`scripts/desktop_defaults.sh`), đổi shell sang Fish, cài Display Manager và chạy `scripts/doctor.sh`.

### `update.sh` (Cập nhật)
Chạy mỗi khi bạn muốn kéo bản mới từ GitHub:
- **Phase 1 — Kéo code & migration:** Hỏi bạn theo nhánh `LATEST` (`main`) hay `STABLE` (tag mới nhất), chạy `pkg_migrate.sh`, bù package còn thiếu (`packages.sh --repair-missing --profile update`, bỏ qua nhóm `OPTIONAL`) và chạy `migrate.sh`.
- **Phase 2 — Tự nhận diện kiểu cài & backup:** Tự biết máy bạn đang dùng Symlink hay Copy và tạo thư mục `~/.backup/` khi cần ghi đè file.
- **Phase 3 — Cập nhật an toàn:**
  - Cập nhật config theo đúng kiểu cài, tự bỏ qua `ONCE_CONFIGS` để giữ tùy chỉnh GUI (Thunar, btop, ...).
  - Không đụng vào đồ cá nhân trong `~/hakucfg`: chỉ thêm file mẫu còn thiếu; riêng `setting.sh` chỉ nâng version khi bạn đồng ý (có backup trước).
  - Kiểm tra bộ visual (`scripts/setup.sh`), thử lại bước kích hoạt còn dở nếu có, hỏi cài/sửa phần thiếu hoặc build lại visual (giữ nguyên repo dev của bạn), và hỏi tải thêm wallpaper mới (`scripts/assets.sh`).
  - Bổ sung desktop defaults (`desktop_defaults.sh --update`), reload dịch vụ (`scripts/reload.sh all`), chốt migration và chạy `scripts/doctor.sh`.

### `link.sh`, `unlink.sh` & `packages.sh` (Chạy lẻ từng món)
Không muốn chạy cả bộ cài? Bạn gọi thẳng từng lệnh:
- **`packages.sh`:** Cài đúng nhóm bạn cần (ví dụ `./packages.sh core niri`).
- **`link.sh`:** Nối symlink cho từng phần (`./link.sh quickshell core`) hoặc toàn bộ config chung + `core` (`./link.sh --all`; muốn link WM thì ghi thêm tên WM, ví dụ `./link.sh --all niri`).
- **`unlink.sh`:** Chỉ gỡ các symlink đúng của HakuSpace, tuyệt đối không xóa file thật hay dữ liệu của bạn.

### `rollback.sh` (Quay xe khi lỗi)
Dùng khi bản update gặp sự cố và bạn muốn lùi lại:
- **Phase 1:** Cho bạn chọn bản backup trong `~/.backup/` (mặc định bản mới nhất), kiểm tra nếu đang chạy Hyprland Floating Mode để tránh hỏng phiên, rồi tạo thêm bản phòng hờ `Rollback_Backup_*`.
- **Phase 2:** Gỡ các symlink HakuSpace hiện tại (bỏ qua `ONCE_CONFIGS`) để khi chép ngược không ghi đè vào file gốc trong repo Git.
- **Phase 3:** Chép file từ backup về lại `~/.config`, `~/.local/bin`, dotfile ở home (`~/.nanorc`, `~/.zshrc`) và desktop entry.

### `doctor.sh` (Bác sĩ bắt bệnh)
Công cụ kiểm tra **chỉ đọc** cho cả Symlink lẫn Copy mode:
- Soi symlink gãy, file/link thiếu hoặc bị ghi đè thành file thật ở `~/.config`, `~/.local/bin` và home.
- Kiểm tra core catalog & chứng thực Settings (`core_metadata.py`), state (`state.sh check`), `~/hakucfg` (`hakucfg.sh check`), migration (`migrate.sh --audit`) và gói runtime (`packages.sh --audit-runtime`).

## Mục Lục (Đọc sâu hơn)

Nếu muốn hiểu kỹ từng mảng bên trong HakuSpace, bạn xem tiếp các mục sau:

1. **[Quản lý Dotfiles (Management)](VN_management.md)**: Symlink vs Copy, migration, cài lẻ từng module và cách gỡ sạch.
2. **[Cài đặt Visual (Visual Setup)](VN_visual-setup.md)**: Bộ GTK, icon, cursor, bật/tắt Visual Ecosystem và nguồn dev trên máy.
3. **[Kiến trúc Hikai](hikai.md)**: Nguyên tắc tổ chức Quickshell, surface, service và hiệu năng ([Settings Schema](../core/settings-schema.md)).
4. **[Thư viện Lõi (Core Libs)](../core/lib.md)** & **[Cấu trúc Core](../../src/core/README.md)**: Thư viện dùng chung, metadata catalog và lớp giao tiếp WM/backend.
5. **[Runtime State](../core/state.md)** & **[Cache](../core/cache.md)**: Khóa state chuẩn, lớp display động và thư mục cache.
6. **[Động cơ Theme (Theme Engine)](../core/theme.md)**: Lấy màu từ hình nền, Light/Dark & Classic và tô màu icon.
7. **[Quản lý Hệ thống (System)](../core/sys.md)** & **[Hyprland Floating Mode](../core/hyprland-floating.md)**: Khóa màn hình, idle, thoát phiên an toàn và Floating Mode trên Hyprland.
8. **[Công cụ Tiện ích (Utilities)](../core/util.md)**, **[Haku Menu (Menu)](../core/menu.md)** & **[Ứng dụng Nhỏ (Mini-Apps)](../core/app.md)**: Chụp/quay màn hình, chỉnh màn hình, đổi shell, Desktop Icons/Widgets và Cava.
9. **Tài liệu cũ (không còn bảo trì):** [Fedora Guide](VN_fedora_guide.md) · [Tích hợp NixOS](../nixos.md).

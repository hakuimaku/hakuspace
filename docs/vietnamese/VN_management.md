# Quản lý Dotfiles như thế nào?

Bản tiếng Anh: [Management](../management.md).

Tài liệu này nói gọn về cách tôi chia nhỏ bộ cài HakuSpace để bạn có thể chạy tự động hoặc gọi lẻ từng phần tùy ý.

---

## 1. Kiến trúc chia module

Hai script ở thư mục gốc (`install.sh` và `update.sh`) chỉ làm nhiệm vụ điều phối, còn việc thật nằm hết trong `scripts/`. Mọi thao tác bạn đều chạy tự động hoặc gõ lẻ bằng CLI được.

```text
install.sh / update.sh
        │
        │ chỉ điều phối
        ▼
   scripts/*.sh
        │
        ├── registry.sh                 (Danh sách chuẩn các file được quản lý)
        ├── runtime.sh                  (Giữ chung Run ID & thư mục backup)
        ├── filesystem.sh               (Thao tác file & backup an toàn)
        ├── core.sh / core_metadata.py  (Danh mục core script & kiểm tra chủ sở hữu Settings)
        └── pkg_migrate.sh              (Chuyển đổi package kèm file lưu dấu)
```

### Dùng chung một thư mục Backup
Mỗi lần bạn chạy `install.sh`, `update.sh` hay bất kỳ script lẻ nào, `scripts/runtime.sh` sẽ tạo đúng một `BACKUP_DIR` cho cả phiên chạy đó. Các script con tự dùng chung thư mục này để máy bạn không bị đẻ ra cả đống thư mục backup vụn vặt.

### Log khi cài đặt và cập nhật
- `./install.sh` và `./update.sh` tự lưu toàn bộ log terminal vào thư mục `log/` trong repo (đã ignore trong Git) và in đường dẫn file log ngay lúc bắt đầu: `install-YYYY-MM-DD_HH-MM-SS.<random>.log` hoặc `update-...log`.
- Tôi dùng lệnh `script` (util-linux) để vẫn giữ được menu tương tác mà bắt đủ stdout/stderr. Mật khẩu bạn gõ (khi tắt echo) không bị ghi vào log.
- Khi `update.sh` kéo code xong và tự chạy lại chính nó (re-exec), log vẫn nối tiếp vào cùng một file và giữ nguyên exit code ở cuối. File log không tự bị xóa sau khi chạy xong.

### Migration và cách xử lý khi nâng cấp lỗi
Mốc migration mặc định hiện tại là `v27.01`, lưu dấu tại `${XDG_STATE_HOME:-$HOME/.local/state}/hakuspace/migrations/v27.01.json` (các mốc cũ `v26.11`, `v26.12`, `v26.12-1` vẫn còn).

Đợt này tự backup và gỡ `~/.local/bin/haku.sh` đã bỏ nếu nó khớp bản HakuSpace cũ hoặc là symlink trỏ về repo; file bạn tự sửa hay symlink trỏ chỗ khác tôi giữ nguyên. Riêng Hikai tự nâng schema settings khi đọc và lưu.

Cách các cờ của `scripts/migrate.sh` hoạt động:
- `--status`: Báo lịch sử migration, trạng thái file đích `~/hakucfg/config/hakumenu-general.json` (`valid`, `missing`, `malformed`, `schema-invalid`, `invalid`, `not-required`) và cờ `completion_eligible`. Lệnh này thoát mã `0` miễn là đọc được trạng thái, nên đừng nhìn mã `0` mà nghĩ migration đã xong — hãy xem `completion_eligible`.
- `--plan`: Chỉ đọc, không sửa file. Trước lần chuyển đổi đầu mà chưa có file đích thì bình thường; nhưng sau khi đã chuyển mà file biến mất, JSON lỗi hoặc trùng khóa thì `--plan` sẽ chặn lại.
- `--apply`: Giữ nguyên các đoạn bạn tự sửa trong JSON (kể cả format và ID), không bao giờ chạy file shell menu cũ. JSON trùng khóa ở bất kỳ tầng nào đều bị từ chối thay vì gộp bừa; file lỗi được giữ nguyên để bạn tự xử lý.
- `--complete`: Kiểm tra lại tất cả các bước và file đích hiện tại. File thiếu hoặc lỗi sẽ báo fail chứ không tự dựng lại menu hay ghi đè đồ bạn đã sửa.
- `--audit` (được `doctor.sh` gọi, chỉ đọc):

| Mã thoát | Ý nghĩa |
| --- | --- |
| `0` | Xong sạch (`applied`/`skipped`), hoặc không cần migration (`not-required`). |
| `1` | Migration lỗi/dở dang, file đích hỏng hoặc còn file cũ chưa dọn. |
| `2` | `unverified`: file đích ổn nhưng thiếu file lưu dấu migration. |
| `3` | `pending-finalization`: các bước và file đích đều ổn, chỉ chờ bước chốt cuối. |

`doctor.sh` sẽ hiện ghi chú rõ với mã `2` và `3` (không báo “Everything is in order”), nhưng máy cài mới sạch sẽ vẫn có thể trả exit `0` kèm ghi chú đó.

**Nếu gặp lỗi migration:**
- Mất file JSON menu: chép lại từ backup hoặc dựng lại từ file menu shell cũ còn giữ.
- JSON sai cú pháp / trùng khóa: mở sửa trực tiếp, tôi không tự ý xóa mục nào của bạn.
- Trùng cả menu shell cũ lẫn file JSON bạn tự tạo: tự gộp phần cần giữ vào JSON rồi đổi tên script cũ sang đuôi `.saved`. Đừng xóa file lưu dấu migration để ép chạy lại đè lên dữ liệu của bạn.

Sửa xong, bạn kiểm tra lại rồi chạy tiếp updater:

```bash
./scripts/migrate.sh --status
./scripts/migrate.sh --plan --to v27.01
python3 -B src/core/shared/general_menu_ctl.py check
./update.sh
```

**Ghi chú về backup và an toàn dữ liệu:**
- Backup nằm ở `BACKUP_DIR` mà updater in ra (thường là `~/.backup/Backup_<run-id>/`). Backup cũ không bao giờ bị ghi đè nội dung khác; file copy dở không được publish, và trước khi xóa file cũ tôi đều `fsync` đủ file backup lẫn thư mục cha lên tới HOME.
- File lưu dấu migration hỗ trợ `XDG_STATE_HOME` tuyệt đối nằm ngoài HOME (phải thuộc quyền của bạn, không cho nhóm khác ghi, không chứa symlink hay `..`). Phần state còn lại, dọn file cũ và backup vẫn nằm gọn trong HOME.
- Khi lỗi giữa chừng, bạn sửa xong rồi chạy tiếp `update.sh` (hệ thống tiến tới tiếp, không tự rollback package). Với GTK/icon, kích hoạt chỉ tính là xong khi đọc ngược lại từ GSettings khớp — file `settings.ini` chỉ dùng để đọc kiểm tra, còn app đang mở vẫn có thể cần mở lại để nạp cache mới.

---

## 2. Hai chế độ cài đặt (Deployment Modes)

### Chế độ 1: Deep Symlink (Mặc định & khuyên dùng)
Quản lý qua `./link.sh` và `scripts/link.sh`.
- **Giữ thư mục thật:** Các thư mục như `~/.config/quickshell` vẫn là thư mục thật, không symlink cả thư mục.
- **Chỉ symlink từng file:** Chỉ những file repo quản lý mới được nối từ `src/home/`.
- **Gọn gàng:** Cache, log hay file app tự đẻ nằm lại ở máy bạn, không làm bẩn repo Git.
- **Sửa là ăn ngay:** Bạn chỉnh file tracked trong `~/.config` là repo cập nhật theo luôn.

### Chế độ 2: Copy truyền thống (Legacy Copy)
Quản lý qua `scripts/legacy_copy.sh`.
- Chép thẳng file từ repo ra máy bạn.
- Tách hẳn khỏi Git: an toàn, nhưng bạn sửa ở `~/.config` sẽ không tự đồng bộ ngược về repo.

`update.sh` và `doctor.sh` tự nhận ra máy bạn đang chạy Symlink hay Copy nhờ `scripts/deploy_mode.sh`.

---

## 3. Các mục đặc biệt

### `ONCE_CONFIGS` (Chỉ copy đúng 1 lần lúc cài)
Các app như Thunar, xfce4, mpv, btop, cava, `mimeapps.list` hay tự ghi trạng thái vào config mỗi lúc bạn dùng.
- Tôi luôn **copy thật** lúc cài mới (`scripts/once_configs.sh`).
- **Không bao giờ symlink** và **không bị ghi đè** khi bạn chạy `./update.sh`.

### `~/hakucfg` (Góc cấu hình riêng của bạn)
Mọi thứ bạn muốn tự chỉnh (autostart, biến môi trường, theme riêng, ghi đè WM) đều đặt trong `~/hakucfg/`, do `scripts/hakucfg.sh` quản lý:
- Cấu hình riêng của Hikai nằm tại `~/hakucfg/hikai/hikai-shell.json`. Nếu bạn còn file cũ ở thư mục gốc, lệnh sync sẽ tự dời vào `hikai/` khi chưa có file mới (có cả hai thì ưu tiên file trong `hikai/` và giữ nguyên file cũ).
- File ghi đè cho từng WM nằm ở `~/hakucfg/wm/` (`hyprland-custom.lua`, `niri-custom.kdl`, `mango-custom.conf`). LabWC ưu tiên Classic nên không có file trong `~/hakucfg/wm/`.
- `~/hakucfg`, `~/hakucfg/config` và `~/hakucfg/config/hakumenu-general.json` phải là thư mục/file thật (không dùng symlink); script và General Menu backend sẽ từ chối nếu là symlink.
- Mặc định tôi không ghi đè file của bạn: thiếu file mẫu thì bổ sung, còn `setting.sh` chỉ nâng version khi bạn bấm đồng ý (có backup trước).

### Desktop Defaults & Mẫu file cho Thunar
Do `scripts/desktop_defaults.sh` lo:
- Thêm vài file mẫu vào `XDG_TEMPLATES_DIR` (mặc định `~/Templates`) cho menu **Create Document** của Thunar, không đè file mẫu bạn đã có.
- Điền các app mặc định XDG MIME bị thiếu hoặc trỏ nhầm `.desktop` không tồn tại (file manager, text editor có fallback `kitty` + `nano`, xem ảnh/video/nhạc, giải nén, trình duyệt), giữ nguyên những app bạn đã chọn sẵn trong `~/.config/mimeapps.list`.
- Khi chạy `./update.sh`, `desktop_defaults.sh --update` chỉ chạy bổ sung một lần (lưu dấu tại `~/.local/state/hakuspace/thunar-defaults-synced`) để không reset sáng/tối hay tạo lại mấy mẫu bạn đã xóa.

### `~/.local/state/hakuspace` (Trạng thái lúc chạy)
Lưu style sinh động, theme và cache runtime.
- Khởi tạo: `scripts/state.sh init`
- Kiểm tra (chỉ đọc): `scripts/state.sh check`

---

## 4. Các lệnh chính ở thư mục gốc

| Lệnh | Tác dụng |
|---|---|
| `./install.sh` | Cài đặt tự động toàn bộ |
| `./update.sh` | Cập nhật tự động toàn bộ |
| `./link.sh [modules]` | Nối Deep Symlink theo module (`--all` chỉ gồm config chung + `core`; truyền thêm tên WM nếu cần) |
| `./unlink.sh [modules]` | Gỡ an toàn symlink của HakuSpace (`--all` chỉ gỡ config chung + `core`; truyền thêm tên WM nếu cần) |
| `./packages.sh [groups]` | Cài các nhóm package qua pacman/yay |
| `./doctor.sh` | Kiểm tra sức khỏe toàn hệ thống (chỉ đọc) |
| `./rollback.sh` | Khôi phục cấu hình từ backup trước đó |

---

## 5. Hướng dẫn sử dụng thủ công (Manual Workflow)

Bạn không cần mở `install.sh` để copy từng đoạn lệnh — cứ gọi thẳng các module bạn muốn.

### Cài HakuSpace từng bước
Ví dụ bên dưới cài cho Niri (đổi `niri` thành `hyprland`, `mango` hoặc `labwc` tùy máy bạn):

```bash
cd ~/hakuspace

# 1. Kiểm tra/cài dependency nền (Arch/yay)
./scripts/dependencies.sh

# 2. Xem trước rồi cài nhóm package
./packages.sh --plan core service optional niri
./packages.sh core service optional niri

# 3. Tạo thư mục nền và copy ONCE_CONFIGS
./scripts/directories.sh
./scripts/once_configs.sh

# 4. Nối config chung + core + config WM
./link.sh --all niri

# 5. Tùy chọn: cài bộ visual (GTK/icon/cursor) và wallpaper
./scripts/setup.sh setup
./scripts/assets.sh

# 6. Tạo state và đồng bộ ~/hakucfg
./scripts/state.sh init
./scripts/hakucfg.sh sync

# 7. Tùy chọn: shell, display manager, desktop defaults
./scripts/shell_setup.sh
./scripts/display_manager.sh
./scripts/desktop_defaults.sh

# 8. Kiểm tra lại toàn bộ
./doctor.sh
```

> [!NOTE]
> Các phần `optional`, assets, shell, display manager và desktop defaults đều không bắt buộc — bạn không dùng phần nào thì bỏ qua phần đó.

### Chỉ lấy Quickshell (Chế độ Hikai)
Nếu bạn đã có sẵn config WM riêng và chỉ muốn dùng vỏ **Quickshell / Hikai**:

```bash
cd ~/hakuspace

./scripts/dependencies.sh
./packages.sh --plan core
./packages.sh core

./scripts/directories.sh
./link.sh quickshell core

./scripts/state.sh init
./scripts/hakucfg.sh sync

~/.local/bin/haku_backend.sh set hikai
~/.local/bin/haku_backend.sh --verify
```

Các config Hyprland, Niri, MangoWM và Labwc đi kèm repo gọi `~/.local/bin/session_start.sh --startup` để chạy đủ autostart. Nếu config WM của bạn đã tự bật các dịch vụ desktop rồi, chỉ cần gọi `~/.local/bin/session_start.sh --early` trong hook khởi động. Lưu ý Hikai cần cả hai module `quickshell` và `core`.

> [!NOTE]
> **LabWC tôi làm chủ yếu cho Classic.** LabWC không có IPC native cho workspace, quản lý cửa sổ hay đổi màn hình động, nên khi bật Hikai trên LabWC shell sẽ chạy ở mức tích hợp giới hạn và hiện nhắc nhỏ (không phải lỗi) khuyên bạn về lại Classic. LabWC cũng không có file riêng trong `~/hakucfg/wm/`.

### Cài lẻ Packages
```bash
./packages.sh core
./packages.sh service
./packages.sh niri
./packages.sh --list
```

### Nối Symlink
```bash
# Nối từng món
./link.sh quickshell
./link.sh kitty
./link.sh niri
./link.sh core

# Nối toàn bộ config chung + core (không gồm WM; muốn link WM thì ghi thêm tên WM)
./link.sh --all
./link.sh --all niri

# Xem danh sách module
./link.sh --list
```

### Gỡ Symlink an toàn
`./unlink.sh` chỉ xóa symlink xác nhận đúng của HakuSpace — không bao giờ xóa file thật, symlink ngoài luồng hay dữ liệu app. Tương tự `./link.sh`, cờ `--all` chỉ áp dụng cho config chung + `core`:
```bash
./unlink.sh quickshell
./unlink.sh niri
./unlink.sh core
./unlink.sh --all
./unlink.sh --all niri
```

### Tạo State & đồng bộ `~/hakucfg`
```bash
scripts/state.sh init
scripts/hakucfg.sh sync
```

### Chẩn đoán với Doctor
`./doctor.sh` hoàn toàn chỉ đọc, không sửa file nào trên máy bạn. Nó quét toàn vẹn symlink (ở Symlink mode), state (`state.sh check`), `~/hakucfg` (`hakucfg.sh check`), metadata core & chứng thực Settings (`core_metadata.py`), migration (`migrate.sh --audit`) và gói runtime Quickshell/QtMultimedia (`packages.sh --audit-runtime`), rồi chỉ đúng lệnh để bạn sửa:
```bash
./doctor.sh
```

---

## 6. Gỡ cài đặt HakuSpace

Tôi không làm script xóa trắng một phát ăn ngay để tránh xóa nhầm đồ của bạn. Cách gỡ an toàn tùy vào kiểu cài bạn đã chọn.

> [!IMPORTANT]
> `./unlink.sh` chỉ dùng cho **Deep Symlink mode**. Nó chỉ gỡ symlink thuộc HakuSpace và giữ nguyên file thật cũng như dữ liệu cá nhân. Đừng tự tay xóa cả `~/.local/bin` hay nguyên thư mục trong `~/.config`.

### 1. Khôi phục cấu hình cũ (nên làm nếu còn backup)
```bash
cd ~/hakuspace
./rollback.sh
```
Chọn đúng bản backup trước khi bạn cài HakuSpace (bản mới nhất có thể là từ lần update gần đây). `rollback.sh` chỉ khôi phục file config được quản lý, không gỡ package hay đổi lại thiết lập hệ thống.

### 2. Gỡ Symlink của HakuSpace
Với **Symlink mode**, gỡ từng phần hoặc gỡ toàn bộ config chung + WM bạn đã cài (xem danh sách bằng `./unlink.sh --list`):
```bash
./unlink.sh quickshell
./unlink.sh niri
./unlink.sh core

./unlink.sh --all niri
./unlink.sh --all hyprland niri mango labwc
```
Với **Copy mode**, `unlink.sh` không xóa file copy — bạn dùng `./rollback.sh` hoặc tự rà từng file copy để xóa.

### 3. Dọn dữ liệu runtime & cá nhân
```bash
rm -rf ~/.local/state/hakuspace
rm -rf ~/.local/share/hakuspace
```
- **`~/hakucfg`** là đồ cá nhân của bạn nên tôi không tự xóa. Chỉ `rm -rf ~/hakucfg` sau khi bạn đã cất những gì cần giữ.
- **`ONCE_CONFIGS`** (`Thunar`, `xfce4`, `mpv`, `btop`, `cava`, `mimeapps.list`) là file copy thật — nên lấy lại từ backup hoặc rà từng file.

### 4. Gỡ Package & hoàn tác thiết lập hệ thống
Package cần bạn tự gỡ vì nhiều gói có thể dùng chung cho việc khác. Xem lại nhóm gói bằng lệnh của repo:
```bash
./packages.sh --list
./packages.sh --dry-run core service niri
```
Nhớ kiểm tra lại các thứ đã chỉnh lúc cài:
- Login shell mặc định (như Fish)
- Display manager / dịch vụ TTY (như Ly)
- Desktop defaults (chế độ tối, app XDG MIME mặc định, file mẫu trong `~/Templates`)
- Cấu hình `/etc/nixos` nếu bạn có dùng NixOS

### 5. Dọn Assets
`scripts/assets.sh` đã tự xóa thư mục clone tạm `~/hakuspace-archive` lúc chạy xong. Bạn chỉ cần chạy lệnh dưới nếu còn sót bản cũ hoặc thư mục `HAKUSPACE_ARCHIVE_SOURCE` tự tạo:
```bash
rm -rf ~/hakuspace-archive
```
Trong `~/.icons`, `~/.themes`, `~/Pictures/Wallpapers`, chỉ xóa đúng các bộ của HakuSpace (đừng xóa cả thư mục).

### 6. Xóa Repo (làm cuối cùng)
Khi mọi thứ đã ổn:
```bash
rm -rf ~/hakuspace
```
Cứ giữ `~/.backup/Backup_*` và `Rollback_Backup_*` thêm một thời gian cho tới khi bạn chắc chắn không cần quay lại nữa.

---
**Tiếp theo:** [Thư viện Lõi (Core Libraries)](../core/lib.md) ➡️

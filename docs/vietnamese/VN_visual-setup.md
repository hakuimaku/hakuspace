# Cài đặt và phát triển bộ giao diện (Visual)

Xem bản tiếng Anh: [Visual Setup](../visual-setup.md).

Tôi chia bộ giao diện HakuSpace thành 2 họ theo từng chế độ shell, cài chung qua `scripts/setup.sh`:
- **Hikai:** `Haku Cursor` (`Haku-Dark` / `Haku-Light`), `Hikaide` / `Hikaide-Light` (GTK), `Hikaide-Symbols` / `Hikaide-Symbols-Light` (icon).
- **Classic:** `Cassettk` (GTK), `Cassetton` (icon), `Cassettsor` (cursor).

Nếu bạn chỉ cài để dùng, máy bạn chỉ giữ đúng file đã cài trong `~/.themes` và `~/.icons`. Lúc cài, script tự clone mã nguồn vào thư mục tạm, build, kiểm tra, chép ra rồi xóa sạch thư mục tạm đó (kể cả khi gặp lỗi hay bị ngắt), không để rác repo trong HOME.

```bash
./scripts/setup.sh setup
./scripts/setup.sh status
./scripts/setup.sh verify
```

Thư mục tạm ưu tiên `$XDG_RUNTIME_DIR` (nếu ghi được), không thì dùng `${TMPDIR:-/tmp}`, và chỉ xóa đúng thư mục do lần chạy đó tạo ra. Riêng `hakuspace-archive` và `scripts/assets.sh` chỉ tải wallpaper.

Khi bạn chạy `./update.sh`:
- Script tự kiểm tra lại file đã cài (kể cả sau khi reboot), giữ nguyên repo dev nếu bạn có trỏ sẵn, và chỉ hỏi cài/sửa những phần bị thiếu (nếu phần thiếu có repo dev thì chạy qua `setup.sh apply`).
- Khi cả 6 thành phần đều đủ, `update.sh` bỏ qua bước hỏi sửa lẻ nhưng vẫn hỏi thêm tùy chọn `"Check for updates and rebuild/replace visual ecosystem components?"` (`scripts/setup.sh update`).
- GTK, icon và con trỏ Haku mặc định (`Haku-Dark` / `Haku-Light`) cần có đủ cả bản tối lẫn bản sáng.

Các lệnh lẻ khi bạn muốn tự thao tác:
- `./scripts/setup.sh verify <component>`: kiểm tra file đã cài (chỉ đọc).
- `./scripts/setup.sh update [component]`: kéo mã nguồn mới nhất về build lại, kể cả khi đã cài sẵn.
- `./scripts/setup.sh apply <component>`: cài đúng 1 thành phần (tải tạm nếu bạn không cấu hình repo dev).

## Cài đặt, chọn theme và kích hoạt

Tôi tách rõ hai việc: **cài sẵn trên máy** và **đang bật dùng**. Cài GTK/icon vào máy không bao giờ tự đè lên Adwaita hay theme ngoài bạn đang xài. Nếu bạn đang dùng theme ngoài, `setup.sh` sẽ hỏi riêng từng món trong 4 bộ GTK/icon (`Hikaide`, `Cassettk`, `Hikaide-Symbols`, `Cassetton`) xem bạn có muốn bật không; bạn chọn không là tôi giữ nguyên theme cũ.

Khi bạn đã dùng họ theme của HakuSpace, hệ thống sẽ tự đổi theo chế độ:
- **Classic:** dùng `Cassettk`, `Cassetton`, `Cassettsor`.
- **Hikai:** chạy theo chế độ sáng/tối bạn chọn trên `Hikaide`, `Hikaide-Symbols`, `Haku-*`.
- Các dòng config GTK và CSS riêng của bạn được giữ nguyên; nếu có symlink `~/.config/gtk-4.0/gtk.css` do HakuSpace quản lý, nó sẽ tự chuyển giữa `Hikaide*` và `Cassettk`.

Mỗi lần chuyển Hikai ↔ Classic hoặc đổi sáng/tối trong Hikai (khi bản con trỏ đích đã cài sẵn), hệ thống tự cập nhật đồng bộ:
- `gsettings` và `~/.icons/default/index.theme`,
- GTK 3/4 `settings.ini` (tên và cỡ con trỏ luôn được ghi; tên GTK/icon chỉ ghi khi đang dùng họ của HakuSpace),
- `~/.config/environment.d/90-hakuspace-cursor.conf` và `~/.config/labwc/environment.d/90-hakuspace-cursor.env`,
- biến môi trường `systemd --user` và D-Bus,
- các file style WM (`niri-style.kdl`, `hyprland-style.lua`, `mangowm-style.conf`), rồi reload compositor đang chạy (`hyprctl setcursor` + `hyprctl reload`, `niri msg action load-config-file`, `mmsg dispatch reload_config`, hoặc `labwc --reconfigure`).

Nếu file đã cài sẵn trên máy, bạn bật hoặc đổi thủ công bằng `appearance_ctl.sh` mà không cần tải lại:

```bash
./src/core/shared/appearance_ctl.sh activate gtk
./src/core/shared/appearance_ctl.sh activate cassettk
./src/core/shared/appearance_ctl.sh activate symbols
./src/core/shared/appearance_ctl.sh activate cassetton
./src/core/shared/appearance_ctl.sh inspect
./src/core/shared/appearance_ctl.sh set-gtk <THEME>
./src/core/shared/appearance_ctl.sh set-icons <THEME>
./src/core/shared/appearance_ctl.sh set-cursor <THEME> [SIZE]
./src/core/shared/appearance_ctl.sh set-cursor-size <SIZE>
./src/core/shared/appearance_ctl.sh apply --force-managed
```

## Chỉnh Visual Ecosystem & Giao diện trong Hikai Settings

Bạn không cần sửa file tay — mọi thứ đều chỉnh trực tiếp trong Hikai Settings:

- **`Settings → Ecosystem → Visual Ecosystem`**: Có công tắc tổng (`visualEcosystem`) và công tắc đồng bộ riêng cho GTK (`visualEcosystemGtk`), Icons (`visualEcosystemIcons`), Cursor (`visualEcosystemCursor`). Tắt món nào là HakuSpace thôi tự đổi món đó, các món còn lại vẫn đồng bộ bình thường.
- **Chọn thủ công GTK / Icon / Cursor**: Khi bạn chọn tay một theme hay con trỏ khác (qua `set-gtk` / `set-icons` / `set-cursor` / `set-cursor-size`), hệ thống tự tắt công tắc Visual Ecosystem của đúng món đó để lựa chọn của bạn không bị reset lúc chuyển Dark↔Light hay Classic↔Hikai. Muốn đồng bộ lại thì bật công tắc lên (chạy `apply --force-managed`).
- **Chế độ màu Dark↔Light & Hyprbar**: Đổi Dark/Light trong Hikai sẽ kéo theo `DesktopColorScheme`, các bản GTK/icon/cursor đang đồng bộ, và trên Hyprland còn chỉnh cả `Settings → WM → Hyprbar` (`hyprbarFollowColorMode`, `hyprbarColorMode`).

## Cách kiểm tra trạng thái kích hoạt

`setup.sh status` tách rõ `installed=yes|no`, `gtk_theme_selected`, `icon_theme_selected` và `activation_pending`. Lựa chọn hiện tại đọc từ GSettings (chỉ fallback sang `settings.ini` khi không có GSettings).

Kích hoạt chỉ được tính là xong khi vừa ghi thành công vừa đọc ngược từ GSettings ra đúng giá trị mới. Nếu GSettings đọc lỗi hoặc timeout, giá trị trong `settings.ini` không đủ để xác nhận — file đã cài vẫn được giữ và trạng thái chờ (`activation_pending`) sẽ tự thử lại ở lần chạy `update` hoặc `verify` sau. Những app bạn đang mở sẵn có thể cần tắt mở lại để làm mới cache style/cursor (không cần reboot máy).

## Dùng repo trên máy khi phát triển (Dev)

Nếu bạn đang tự chỉnh sửa theme, trỏ thẳng đường dẫn tuyệt đối tới thư mục repo trên máy bằng biến môi trường:

| Thành phần | Biến môi trường |
| --- | --- |
| `cursor` | `HAKU_CURSOR_SOURCE` |
| `gtk` | `HAKU_GTK_THEME_SOURCE` |
| `symbols` | `HAKU_ICON_THEME_SOURCE` |
| `cassettk` | `HAKU_CASSETTK_SOURCE` (dự phòng: `CASSETTK_SOURCE`) |
| `cassetton` | `HAKU_CASSETTON_SOURCE` (dự phòng: `CASSETTON_SOURCE`) |
| `cassettsor` | `HAKU_CASSETTSOR_SOURCE` (dự phòng: `CASSETTSOR_SOURCE`) |

```bash
HAKU_CURSOR_SOURCE="$HOME/src/haku-cursor" \
HAKU_GTK_THEME_SOURCE="/mnt/themes/hikade-gtk-theme" \
HAKU_ICON_THEME_SOURCE="$HOME/repos/hikaide-symbols" ./scripts/setup.sh setup

./scripts/setup.sh path symbols
./scripts/setup.sh apply cursor
./scripts/setup.sh apply gtk
./scripts/setup.sh apply symbols
./scripts/setup.sh apply all
```

Tôi dùng trực tiếp repo bạn trỏ vào và **không bao giờ xóa, `git pull`, `reset`, `stash` hay đổi nhánh** của bạn. `setup` và `apply` build thẳng từ code hiện tại (kể cả thay đổi chưa commit hay thư mục không phải Git). Lệnh `setup.sh update` sẽ tự bỏ qua những thành phần có repo dev để bạn tự quản lý Git rồi chạy `apply`.

Biến môi trường luôn ưu tiên hơn đường dẫn đã lưu. Khi `setup`/`apply` thành công với nguồn bạn chỉ định, đường dẫn được nhớ tại `~/.local/state/hakuspace/state/[system].visual-sources.json`; muốn quay lại chế độ tải tạm thì xóa key tương ứng trong file đó. File cũ `appearance.env` không còn được chạy.

Cờ chờ đồng bộ lưu ở `[system].visual-reconcile.pending`. Nếu lần kích hoạt trước bị lỗi, lượt `update` hoặc `verify` kế tiếp sẽ ưu tiên thử kích hoạt lại trước mà không tải/build lại nguồn.

## Tạo VS Code Multi-root Workspace

Công cụ tiện cho lúc code (không nằm trong quy trình cài bình thường):

```bash
./scripts/setup.sh workspace
./scripts/setup.sh workspace /custom/path/HakuSpace.code-workspace
```

File mặc định tạo ở `~/HakuSpace.code-workspace`, gom sẵn thư mục gốc HakuSpace, 3 repo Hikai bắt buộc (`cursor`, `gtk`, `symbols`) và bất kỳ repo Classic nào bạn đã cấu hình (`cassettk`, `cassetton`, `cassettsor` — tối đa 7 thư mục), rồi in lệnh `code <workspace-file>` để bạn tự mở. Settings và folder có sẵn trong file workspace cũ được giữ nguyên. Nếu máy bạn còn sót thư mục cũ `hakuspace/ecosystem/<repo>`, tôi chỉ cảnh báo chứ không tự xóa hay di chuyển.

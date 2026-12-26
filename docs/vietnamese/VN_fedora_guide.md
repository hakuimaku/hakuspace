# Fedora - Cài đặt HakuSpace

Xem bản tiếng Anh: [Fedora Guide](../fedora_guide.md)

> [!WARNING]
> Đây là hướng dẫn cũ (legacy). Hiện tại tôi **chỉ phát triển và test trên Arch Linux**, không hỗ trợ Fedora nữa.
> Các lệnh cài package dưới đây viết từ trước khi có Hikai/Quickshell (thiếu `quickshell`, Qt6 multimedia và nhiều công cụ mới, còn `hyprland-guiutils` thì không cần nữa). Bạn hãy đối chiếu danh sách gói chuẩn ở [`src/packages/pkg-*.txt`](../../src/packages/), và lưu ý Fedora mới có PEP 668 chặn `pip install` thẳng vào hệ thống (bạn cần dùng venv, `pipx` hoặc `--user`).

## Trước khi bắt đầu
- Dành cho bạn nào muốn thử đem HakuSpace sang Fedora :)
- Bạn cần quen dùng terminal cơ bản trên Fedora.
- Hướng dẫn này từng viết cho Fedora Workstation 44 và không còn được test với bản HakuSpace mới. Tên gói ở bản Fedora khác có thể hơi lệch.

---

## Tắt Weak Dependencies (tùy chọn)
Weak dependency là các gói phụ không bắt buộc khi cài phần mềm. Nếu bạn muốn hệ thống gọn nhẹ hơn, mở `/etc/dnf/dnf.conf`:

```bash
sudo nano /etc/dnf/dnf.conf
```

Thêm dòng sau vào mục `[main]`:
```bash
install_weak_deps=False
```

> Xem thêm: [Fedora Packaging Guidelines - Weak Dependencies](https://docs.fedoraproject.org/en-US/packaging-guidelines/WeakDependencies/#_weak_dependencies)
>
> Cài xong HakuSpace, bạn có thể xóa dòng này nếu muốn Fedora quay lại mặc định.

---

# Các bước cài đặt

## 1. Cập nhật hệ thống
Mở terminal và chạy:

```bash
sudo dnf upgrade --refresh
```

---

## 2. Cài các package cần thiết

### A-1. Niri
Cài Niri từ COPR `yalter/niri`:
```bash
sudo dnf copr enable yalter/niri
sudo dnf install niri gammastep
```

### A-2. Hyprland
Cài Hyprland từ COPR `lionheartp/Hyprland`:
```bash
sudo dnf copr enable lionheartp/Hyprland
sudo dnf install hyprland hyprsunset hyprland-guiutils
```

### A-3. Mango
```bash
sudo dnf install --nogpgcheck --repofrompath 'terra,https://repos.fyralabs.com/terra$releasever' terra-release
sudo dnf install mangowm gammastep
```

### A-4. Labwc
```bash
sudo dnf install labwc gammastep
```

---

### B. XDG Desktop Portal và gói đi kèm
Cài phần dùng chung trước:
```bash
sudo dnf install xdg-desktop-portal xdg-desktop-portal-gtk xdg-utils mate-polkit gnome-keyring
```

- Cho **Niri**:
```bash
sudo dnf install xdg-desktop-portal-gnome
```

- Cho **Hyprland**:
```bash
sudo dnf install xdg-desktop-portal-hyprland
```

- Cho **Mango** và **Labwc**:
```bash
sudo dnf install xdg-desktop-portal-wlr
```

---

### C. Package **cốt lõi** của HakuSpace

- **Gói chính** (`scottames/awww`, `lionheartp/Hyprland`, `atim/starship`):
```bash
sudo dnf install waybar rofi swaync kitty fastfetch fish direnv zoxide eza

sudo dnf copr enable scottames/awww
sudo dnf install awww

sudo dnf copr enable lionheartp/Hyprland
sudo dnf install mpvpaper hypridle hyprlock
sudo dnf install nwg-look

sudo dnf copr enable atim/starship
sudo dnf install starship
```

- **Dependency cho script của tôi**:
```bash
sudo dnf install jq ImageMagick python3-gobject gtk-layer-shell vte291

sudo dnf install python3-pip
pip install colorthief
```

- **Tiện ích đi kèm**:
```bash
sudo dnf install wl-clipboard cliphist grim slurp mpv imv
```

- **File manager và công cụ giải nén**:
```bash
sudo dnf install thunar thunar-archive-plugin thunar-volman file-roller gvfs gvfs-mtp tumbler ffmpegthumbnailer 7zip unrar unzip zip
```

- **Font**:
```bash
sudo dnf install google-noto-sans-cjk-fonts google-noto-emoji-fonts google-noto-fonts-common
```

> [!IMPORTANT]
> Bạn cần cài **Nerd Font** để shell hiển thị đúng **icon**.
>
> Tải **JetBrains Nerd Font** tại đây: https://github.com/ryanoasis/nerd-fonts/releases/download/v3.4.0/JetBrainsMono.zip

```bash
# Đảm bảo file font nằm ở ~/Downloads/JetBrainsMono.zip
unzip ~/Downloads/JetBrainsMono.zip -d ~/Downloads/JetBrainsMono
mkdir -p ~/.local/share/fonts
cp -r ~/Downloads/JetBrainsMono ~/.local/share/fonts
```

- **Gói tùy chọn**:

Zen Browser (`sneexy/zen-browser`):
```bash
sudo dnf copr enable sneexy/zen-browser
sudo dnf install zen-browser
```

VS Code:
```bash
sudo rpm --import https://packages.microsoft.com/keys/microsoft.asc
echo -e "[code]\nname=Visual Studio Code\nbaseurl=https://packages.microsoft.com/yumrepos/vscode\nenabled=1\ngpgcheck=1\ngpgkey=https://packages.microsoft.com/keys/microsoft.asc" | sudo tee /etc/yum.repos.d/vscode.repo > /dev/null
sudo dnf install code
```

> [!TIP]
> Xem thêm các gói tùy chọn ở [đây](../../src/packages/pkg-optional.txt).

---

## 3. Cài cấu hình HakuSpace

**Đừng** chạy `./install.sh` trên Fedora vì bộ cài sẽ dừng ngay ở bước kiểm tra Arch (`scripts/dependencies.sh`). Thay vào đó, bạn đi theo **Manual Workflow** trong [Quản lý Dotfiles](./VN_management.md#5-hướng-dẫn-sử-dụng-thủ-công-manual-workflow) (bắt đầu từ `./scripts/directories.sh`, bỏ qua `scripts/dependencies.sh` và `./packages.sh`).

---

Xong xuôi thì bạn khởi động lại máy rồi đăng nhập vào window manager đã chọn nhé.

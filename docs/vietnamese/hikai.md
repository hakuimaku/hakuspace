# Hikai

Tài liệu này ghi lại kiến trúc và các nguyên tắc tôi dùng khi làm Hikai.
Tôi không liệt kê từng tính năng, thiết lập, token hay giá trị mặc định ở đây.
Bạn cứ mở thẳng code hiện tại để xem những chi tiết đó.

[English](../hikai.md)

## Hikai là gì

Hikai là chế độ shell dựa trên Quickshell của HakuSpace, song song với Classic.
Thay vì gom nhiều widget rời rạc, Hikai hoạt động như một shell thống nhất với state, service, surface và phần tích hợp dùng chung.

## Cách đọc tài liệu này

Bạn nên đọc phần mô hình tư duy và nguyên tắc ownership trước, rồi mới xem các phần liên quan tới chỗ bạn sắp sửa.
Đây là khung quy ước để tổ chức code cho gọn, không phải khẳng định mọi file cũ đã chuẩn 100%.

Muốn lần theo hành vi thực tế, bạn bắt đầu từ [source của shell](../../src/home/.config/quickshell/hakuspace/).
Hãy lần theo owner của hành vi đó ra các chỗ gọi liên quan trước khi sửa.
Tên biến, schema, giá trị mặc định hay lệnh hỗ trợ thì tra trực tiếp trong code, đừng suy đoán từ tài liệu này.

## Mô hình tư duy

Mọi tương tác bình thường trong Hikai đi theo một vòng khép kín:

```text
sự kiện bên ngoài
    -> service/backend
    -> state chung
    -> lớp hiển thị
    -> thao tác của bạn
    -> action/backend chung
    -> cập nhật state đã xác nhận
```

Service runtime theo dõi hệ thống bên ngoài. State chung quy mọi thứ về cùng một cách hiểu.
Lớp hiển thị chỉ vẽ state đó và chuyển thao tác của bạn thành yêu cầu.
Lớp trừu tượng WM lo giao tiếp với compositor, backend xử lý nghiệp vụ, còn lớp lưu bền giữ các lựa chọn của bạn qua nhiều phiên.

Một surface đóng lại không có nghĩa là service của nó dừng theo. Hiện cùng một dữ liệu trên màn hình khác thì dùng lại đúng owner đó, không đẻ thêm nguồn dữ liệu mới.

## Kiến trúc runtime

Quickshell ghép runtime của shell, các service dùng chung và các surface gắn theo từng màn hình.
Vòng đời phiên lo việc bật, tắt và khôi phục; component UI không bao giờ tự gọi thêm một phiên shell mới.
Reload cũng là một bước chuyển vòng đời, nên code khởi tạo và dọn dẹp phải chịu được reload mà không làm trùng process, subscription hay chủ sở hữu protocol.

Model và phần điều phối chung nằm trong [services](../../src/home/.config/quickshell/hakuspace/services/), còn giao diện và control dùng lại nằm trong [components](../../src/home/.config/quickshell/hakuspace/components/).
Thao tác hệ thống đi qua service tương ứng, [backend của Hikai](../../src/core/hikai/) hoặc [script dùng chung](../../src/core/shared/).
Cách định tuyến lệnh công khai bạn xem thêm ở [kiến trúc core script](../../src/core/README.md).

Đừng nhét việc nặng hay IO bên ngoài vào binding render. Khi hệ thống có sự kiện, hãy ưu tiên nghe sự kiện thay vì polling lặp lại.
Tác vụ tốn tài nguyên thì dùng chung và tự giải phóng khi không còn ai dùng.
Chẳng hạn, `IconResolver` chạy một luồng theo dõi icon chung cho cả shell thay vì để từng surface phụ thuộc cache `QIcon` cũ, còn các panel nặng như `AgentPanel` chỉ tải khi mở thông qua `LifecycleLoader`.

## State và ownership

Mỗi phần state chỉ có đúng một owner. Owner quyết định ý nghĩa, nhận yêu cầu đổi và kiểm tra tính hợp lệ.
Chỗ khác chỉ đọc hoặc gửi yêu cầu hành động, tránh chuyện hai surface cùng giữ hai bản dữ liệu mâu thuẫn nhau.

Tách rõ state của backend/protocol với state hiển thị. Service giữ dữ liệu hệ thống trả về và kết quả lệnh thành công hay thất bại.
Surface chỉ giữ mấy thứ cục bộ như hover, chữ đang gõ tìm kiếm hay vị trí đang chọn nếu nơi khác không cần biết.
Ẩn một surface không được vô tình tắt service chung hay xóa dữ liệu của nó.

Khi nhiều surface cần thống nhất tương tác (ai đang mở, mở từ đâu, trên màn hình nào), hãy đưa về một coordinator chung.
Host cửa sổ lo vị trí và vòng đời cửa sổ, còn phần ruột bên trong giữ action và điều hướng để đổi kiểu hiển thị không phải viết lại tính năng.

Tách rõ **lựa chọn bạn muốn** với **trạng thái đang áp dụng được**. Một tùy chọn bạn lưu có thể tạm chưa chạy được vì layout hay compositor hiện tại chưa hỗ trợ.
Hãy tính trạng thái áp dụng ở đúng một chỗ, và tuyệt đối không xóa lựa chọn của bạn chỉ vì lúc này nó chưa có hiệu lực.

State lưu lâu dài và state UI tạm có vòng đời khác nhau. Chỉ lưu ra đĩa những lựa chọn có chủ đích và dữ liệu cần giữ qua các phiên; còn vị trí chuột, anchor hay tiến độ animation cứ để ở runtime.

Với dữ liệu cho phép sửa, phân biệt rõ 4 thứ: bản đã lưu, bản nháp (draft), bản xem trước (preview) và thao tác đang chạy.
Trạng thái chưa lưu (dirty) suy ra từ draft so với bản đã lưu. Preview không có nghĩa là đã lưu, và reset draft không đồng nghĩa với ghi đè lên đĩa.

Kết quả bất đồng bộ trả về phải khớp đúng yêu cầu, draft hoặc object đã gửi đi.
Phản hồi cũ không được ghi đè sửa đổi mới hơn, đụng vào surface mới hay gọi vào object đã bị hủy.
Nếu lưu lỗi, giữ nguyên draft để bạn sửa tiếp; nếu lưu nhiều phần mà có phần thành công phần lỗi, báo đúng như vậy và giữ lại phần chưa lưu.

Quản lý ownership đi kèm trách nhiệm dọn dẹp: đóng, chuyển màn hình hay ẩn đi là phải trả focus, vùng input, lease và subscription.
Đóng logic có thể xảy ra trước khi animation đóng chạy xong; chỉ giữ phần hình ảnh để chạy nốt hiệu ứng, khóa hẳn input để control ẩn không bấm nhầm được.
Nếu bạn mở lại giữa lúc đang đóng, thao tác mở lại luôn thắng callback đóng cũ.

## Các loại surface của shell

Chọn đúng loại surface theo cách bạn tương tác với nó:

| Loại | Vai trò chính |
| --- | --- |
| Chrome thường trực | Nằm cố định trong bố cục desktop và giữ chỗ (exclusive zone) trên work area nếu cần. |
| Popup tạm | Hiện nhanh gần chỗ vừa bấm và có quy tắc tự đóng rõ ràng. |
| Panel | Chứa tác vụ kéo dài, có vị trí, focus và cách đóng rõ ràng. |
| Overlay | Nổi đè lên các cửa sổ khác; cần quyết định rõ có chặn nền (modal) hay không. |
| Menu | Hiện danh sách lệnh hoặc lựa chọn gắn với ngữ cảnh vừa gọi. |
| OSD | Báo nhanh thay đổi (âm lượng, độ sáng...) mà không cướp chuột hay bàn phím. |

Mỗi surface phải xác định rõ: ai sở hữu, hiện trên màn hình nào, neo vào đâu, vùng nào nhận chuột, có lấy focus bàn phím không và khi nào giải phóng.
Có vẽ hình không có nghĩa là phải chặn chuột. Vùng trong suốt mặc định cho chuột đi xuyên qua trừ khi tương tác đó cố tình giữ lại.
Overlay phủ toàn màn hình không tự biến thành modal.

Tách rõ vị trí cửa sổ, hình vẽ, vùng nhận input và phần không gian giữ chỗ.
Nếu chia làm nhiều cửa sổ để vẽ và nhận input cho cùng một surface, cả hai phải tính từ cùng một geometry và state chuyển tiếp.
Chỉ giữ chỗ trên desktop đúng một lần theo kích thước thật, không kéo exclusive zone chạy theo animation.

Các overlay giám sát không modal kéo rời từ menu (`HakuMenu`) hay panel dùng chung một lease dữ liệu cho tới khi cả surface gốc lẫn mọi pill rời đều đóng.
Cửa sổ overlay chỉ đặt input mask vừa khít các pill đang hiện (chỉ mở rộng toàn màn hình lúc bạn đang kéo thả) để phần còn lại xuyên chuột hoàn toàn.
Các pill này bỏ qua vùng work area để đặt tự do và tự hít mép tránh đè lên nhau.

Widget trên nền desktop (`DesktopWidgetsWindow`) nằm ở `WlrLayer.Bottom`, dùng chung lưới với Desktop Icons để không đè lên nhau, tự tạm dừng khi có cửa sổ fullscreen và chỉ lấy focus bàn phím lúc bạn đang sửa widget.
Khu vực Agent cạnh dưới tách thành thanh chạm nhẹ (`AgentTrigger`) và ngăn kéo có Flare chỉ tải khi mở (`AgentPanel`).

### Quy tắc 2 layer cho Flare Surface gắn workarea
Mọi panel, popup hoặc menu gắn mép workarea có tai thỏ cong Flare (nối liền với `RoundedScreen` hoặc thanh Bar) phải tách làm 2 layer:
- **Layer 1 - Nền Flare (`WlrLayer.Top`)**: Chỉ vẽ hình `FlareSurface` và phần tai thỏ. Không nhận chuột (`mask: Region {}`), không nhận focus. Các panel gắn cố định giữ `PanelWindow` này map sẵn (`visible: true; mask: Region {}`) để compositor không đẩy surface `Top` mới map lên đè cửa sổ fullscreen, còn `FlareSurface` bên trong ẩn ngay khi `!hasFullscreen` (đọc từ `ToplevelManager`). Các surface tạm như `NotificationPopupFlare` chỉ map nền `Top` khi có popup ngoài fullscreen để lúc rảnh không tốn GL surface.
- **Layer 2 - Thân nội dung (`WlrLayer.Overlay` / `ShellTransitionState.chromeOverlayLayer`)**: Vẽ khung bo góc độc lập (`Rectangle` bo `Theme.hugRadius`), tuyệt đối không có tai thỏ Flare. Chứa toàn bộ nội dung, focus và input, đồng thời nằm dưới màn chuyển cảnh shell qua `ShellTransitionState.chromeOverlayLayer`. Khi có app fullscreen, thân thẻ nổi gọn gàng như một popup bo góc bình thường.
Bạn có thể lấy mẫu từ `components/base/FlarePanelWindow.qml`, `components/hakumenu/HakuMenuAttachedFlare.qml` và `components/AgentPanel.qml`.

### Quy tắc Tooltip
Tôi chuẩn hóa tooltip thành 2 loại, dùng chung token trong `config/Design.qml` và `services/Theme.qml`:
- **Workarea Tooltip (trên thanh bar)**: Tooltip dạng Flare gắn mép màn hình, tải theo nhu cầu qua `components/WorkareaTooltipHost.qml` (`WlrLayer.Top`, xuyên chuột, `Base.TooltipLayer`) do `TooltipManager` điều phối. Các thanh bar (`TopBar`, `LeftBar`, `Taskbar`, `DockBar`) chỉ báo cạnh neo và vị trí, không chừa khoảng trống thừa trong cửa sổ bar lúc rảnh.
- **Floating Tooltip (trong panel/overlay)**: Khung nổi gọn (`components/base/FloatingTooltip.qml` và nhóm token `Theme.floatingTooltip*`) dùng bên trong panel, drawer, dashboard, settings và workspace overlay, không sinh Flare hay layer thừa.

## Tích hợp window manager

Component UI chỉ hỏi model chung hoặc gọi action chung, không tự đi nói chuyện với protocol của từng compositor.
Mọi thứ liên quan đến nhận diện WM, dịch sự kiện và lệnh native đều nằm sau lớp trừu tượng WM hoặc backend tương ứng.

Phần nào các WM hiểu giống nhau thì gom về một chuẩn. Phần nào compositor không hỗ trợ thì báo thẳng là không có, đừng bịa giá trị hay giả vờ WM nào cũng như nhau.
Giữ đúng ranh giới giữa state toàn cục, state theo màn hình, active và focused theo cách compositor phân biệt.
Lọc theo output và chọn đích cho action phải nằm ở contract này, không để mỗi surface tự đoán.

`services/WM/WM.qml` tự chọn backend theo phiên đang chạy và chuyển về `NullBackend` với compositor không có IPC native (như LabWC, đi kèm `WM.displayName` và `WM.labwcSession`).
Các surface và Settings đọc khả năng từ đây thay vì tự kiểm tra biến môi trường rải rác.

Đọc thông số màn hình, áp dụng trực tiếp và ghi lớp cấu hình màn hình thuộc về `DisplayService` và `src/core/hikai/display_ctl.py`.
File lưu màn hình tuân theo 3 tầng của compositor (`base -> dynamic -> ~/hakucfg/wm/`), giữ đúng thứ tự ưu tiên từng WM (như quy tắc dòng đầu thắng của MangoWM) và bỏ qua compositor không có IPC chỉnh màn hình động (LabWC).

## Cấu hình và lưu bền

Chỉ cho cấu hình những gì thực sự hữu ích với bạn; các quy tắc cố định của kiến trúc cứ để trong code.
Chỉ lưu preference và dữ liệu của bạn ra đĩa; trạng thái khả dụng, hover, focus hay tác vụ đang chạy giữ ở runtime.
File theme sinh tự động, file cài đặt bạn lưu và cache tạm có owner riêng, không tự ghi đè nhau.

UI đọc/sửa cài đặt qua store chung. Store giữ draft, preview và trạng thái lưu; backend lo kiểm tra dữ liệu và ghi file.
Kiểm tra trên UI chỉ để tiện cho bạn, còn backend bắt buộc phải kiểm tra lại mọi thứ từ mọi nơi gọi (kiểu dữ liệu, giá trị hợp lệ, đường dẫn, phiên bản file).
Ghi file an toàn, giữ nguyên nội dung và quyền truy cập những phần không liên quan. Nếu đọc file bị lỗi thì báo lỗi, không biến dữ liệu hợp lệ thành rỗng.

Migration nằm ở lớp lưu trữ, không để UI tự xử lý.
Giữ nguyên lựa chọn của bạn, chạy lại nhiều lần không hỏng, và bị ngắt giữa chừng vẫn phục hồi được.
Migration bắt buộc phải chạy trước khi các dịch vụ liên quan đọc file; thao tác đọc bình thường không được âm thầm ghi lại file của bạn.
Muốn xem danh sách option, schema và mặc định hiện tại, bạn vào [controller thiết lập Hikai](../../src/core/hikai/), [controller dùng chung](../../src/core/shared/) và các store tương ứng.

### Settings và cá nhân hóa

Settings có một cột danh mục phân nhóm và một ô tìm kiếm chung tìm theo danh mục, tên hiển thị lẫn tên khóa lưu trữ.
`SettingsCatalog.js` tự ẩn hiện tùy chọn và lọc kết quả tìm kiếm theo WM cùng khả năng của shell đang chạy (ví dụ mục riêng của Hyprland sẽ ẩn trên WM khác), đồng thời bỏ bớt các file cấu hình chỉ dành cho Classic khỏi trình sửa config khi chạy Hikai.

Đa số thiết lập tự lưu qua `SettingsCoordinator`: công tắc/dropdown lưu ngay, còn thanh trượt thì đợi dừng kéo một chút rồi mới lưu.
Những phần sửa nhiều trường hoặc sửa thẳng file như trình sửa config và cài đặt Agent vẫn giữ nút lưu/hủy riêng.
Thanh footer chỉ hiện nút thử lại, hoàn tác hoặc khởi động lại khi thực sự có lỗi, preview hay yêu cầu restart; nếu bạn đóng cửa sổ lúc còn thay đổi chưa lưu hoặc lưu lỗi, hộp thoại sẽ hỏi `Keep Editing`, `Discard & Close` hoặc `Save & Close`.

Trang Change Theme native và Hikai Settings gọi thẳng controller theme và appearance dùng chung, còn picker scheme Rofi nằm bên Classic.
Khi mở hộp thoại chọn thư mục/ảnh của hệ thống, layer gọi sẽ tạm nhả bàn phím và hạ xuống dưới cửa sổ app; đóng hộp thoại xong chỉ lấy lại quyền nếu surface đó vẫn còn mở.
Mọi surface overlay (kể cả Temp Note đang ghim) đều đi qua `UiState.claimInteraction` để chuyển quyền bàn phím rõ ràng, không giẫm chân nhau.

### Không gian chỉnh sửa ảnh

`services/ImageEditor.qml` quản lý một phiên chỉnh sửa không làm hỏng ảnh gốc.
Các host overlay theo từng mục đích (`ImageEditorOverlay`, `AvatarEditorOverlay`, `WallpaperEditorOverlay`) chỉ tải khi mở, tự giữ cửa sổ toàn màn hình và quyền bàn phím tách biệt với Dashboard/Navigation, và chỉ giải phóng qua `LifecycleLoader` sau khi animation đóng xong.

Nét vẽ, phép xoay/lật và khung cắt đều lưu theo tọa độ chuẩn hóa trên ảnh đã xoay đúng chiều, chỉ gộp thành ảnh thật khi bạn xuất file.
Nếu màn hình đang mở bị rút ra, bản nháp tự dời sang màn hình khác; reload shell sẽ hủy nháp chưa lưu mà không đụng ảnh gốc; còn mở lại đúng ảnh đó giữa lúc đang đóng thì đảo ngược thao tác đóng.

`src/core/hikai/image_edit_ctl.py` lo phần đọc thông tin và xuất ảnh.
Nó chỉ nhận file ảnh thông thường trên máy, từ chối symlink và ảnh gốc bị sửa đổi giữa chừng, xuất tạm vào thư mục runtime riêng rồi ghi an toàn (atomic) theo từng chế độ: ghi đè kèm copy clipboard cho ảnh chụp màn hình, Save As không ghi đè cho ảnh thường, hoặc định dạng cố định cho avatar và wallpaper.

### Chế độ màu Hikai

Hikai có hai chế độ Dark và Light, lưu trong `~/hakucfg/hikai/hikai-shell.json` cùng cơ chế đồng bộ bộ giao diện Visual Ecosystem.
Mỗi màu accent (tự chọn hoặc lấy từ wallpaper) đều sinh sẵn một cặp tối và sáng đạt chuẩn tương phản.
`Theme.qml` đổi màu trực tiếp từ `quickshell.json` mà không phải chạy lại bộ sinh màu.

Khi bạn chuyển sang Classic, hệ thống chuyển sang giao diện retro và bảng 9 scheme của Classic nhưng vẫn nhớ nguyên chế độ Dark/Light của Hikai để lúc quay lại tự khôi phục đúng như cũ.
Xem thêm [quy ước theme](../core/theme.md).

## Phong cách và chuyển động

Ưu tiên dùng chung ngôn ngữ hình ảnh, token theme và các control có sẵn trước khi tự viết style riêng.
Dùng lại hành vi chung nhưng giữ dáng dấp hợp với mục đích từng surface.
Các trạng thái focus, đang chọn, hover và khóa (disabled) phải dễ nhìn ở cả Dark lẫn Light, bằng cả chuột lẫn bàn phím.

Geometry chỉ cần một nơi tính cạnh gắn, vùng an toàn và đổi tọa độ cho từng màn hình.
Chỗ khác chỉ việc hỏi lại thay vì tự copy offset từ component khác.
Tách riêng phần tính hình dạng, phần vẽ, phần bố cục và phần chuyển động khi chúng có trách nhiệm khác nhau.

Chuyển động phải cho thấy rõ thay đổi trạng thái và nối mượt khi bị ngắt hay đảo chiều.
Phản hồi của nút bấm thông thường nên giữ gọn trong khung bố cục ổn định. Chuyển cảnh surface có thể đổi kích thước, nhưng vùng bấm và focus phải luôn khớp trạng thái thật.
Đổi cạnh neo không được làm ngược nội dung hay lệch vùng bấm.
Muốn xem thông số màu, kích thước hay tốc độ animation, bạn tra trực tiếp trong code thay vì tìm trong docs.

## Input, focus và nhiều màn hình

Quyền bàn phím và chuột phải có chủ rõ ràng. Cửa sổ vừa lấy lại focus không có nghĩa là bạn vừa bấm phím mới.
Chỉ bắt đúng phím mình cần, đừng chặn việc gõ chữ hay thao tác điều khiển bình thường.
Mọi tính năng bấm chuột được đều nên có đường đi bằng bàn phím và viền focus dễ thấy.
Khi đóng, hủy hộp thoại xác nhận lớp trong cùng trước khi đóng lớp ngoài; không làm mất phần bạn chưa lưu.

Xác định rõ lúc nào surface bắt đầu nhận input và lúc đóng thì nhả ngay.
Di chuột từ nút kích hoạt sang popup nên dùng vùng an toàn (safe zone) tính từ tọa độ thật, kể cả khoảng đường di chuột.
Nếu bạn kéo một thẻ ra khỏi menu để ghim lên màn hình, cơ chế tự đóng khi chuột rời menu sẽ tạm nghỉ cho tới khi chuột quay lại menu hoặc bạn tự đóng nó.
Không thêm timer vu vơ hay lớp chặn chuột toàn màn hình để che lỗi ownership.

Mỗi yêu cầu đặt vị trí phải kèm danh tính màn hình và hệ tọa độ rõ ràng.
Phân biệt tọa độ theo màn hình, tọa độ trong cửa sổ và pixel vật lý; đổi qua lại bằng hàm geometry chung.
Có anchor thật từ chỗ bấm thì dùng nó, không có thì phải có quy tắc chọn màn hình rõ ràng.

Dùng chung một preference không có nghĩa là hiện chung một vị trí. Chuyển tương tác sang màn hình khác phải trả sạch focus, anchor và lease của màn hình cũ.
Khi tháo màn hình, đổi scale hay đổi bố cục, không được để lại cửa sổ ma, vùng giữ chỗ cũ hay subscription bị trùng.
Do Hikai chạy Quickshell với `QSG_RENDER_LOOP=basic`, các cửa sổ layer-shell kế thừa `components/base/LayerWindow.qml` (tích hợp sẵn `components/base/SurfaceScaleResync.qml`) để khi bạn đổi scale hoặc độ phân giải, khung viewport swapchain và vị trí neo tự đồng bộ lại mà không cần reload shell.

## IPC và tích hợp bên ngoài

IPC và các lệnh công khai chỉ là cửa vào để gọi action chung, không viết lại một bản xử lý riêng.
Giữ logic nghiệp vụ tách khỏi UI để cả shell lẫn lệnh terminal đều dùng chung một đường đã kiểm tra kỹ.
Dùng tên lệnh và ID cố định thay vì đoán lệnh từ chữ hiển thị trên nút.

Kiểm tra dữ liệu ngay ở cửa vào, kể cả việc màn hình hay nguồn dữ liệu có tồn tại hay không.
Tách riêng yêu cầu vừa gửi với kết quả đã xác nhận, truyền lỗi ra rõ ràng và có cách hủy/dọn khi lệnh chờ quá lâu.
Khi đổi interface, giữ tương thích cho các nơi đang gọi hoặc cập nhật đồng loạt cả nơi gọi lẫn kiểm thử.
Xem danh sách target và tham số IPC hiện tại trực tiếp ở điểm vào runtime và code backend.

## Thêm hoặc đổi một tính năng

1. Chốt xem ai sở hữu hành vi này và nó sống trong bao lâu.
2. Phân rõ đâu là state chuẩn, đâu là state suy ra và đâu là state UI tạm.
3. Đưa IO bên ngoài và thao tác ghi dữ liệu vào sau service hoặc backend.
4. Chọn đúng loại surface và tận dụng nội dung/action có sẵn.
5. Chốt rõ focus, vùng input, nguồn kích hoạt, anchor và quy tắc màn hình.
6. Chỉ nối lưu ra đĩa cho những gì cần giữ qua phiên; thêm kiểm tra dữ liệu và migration nếu cần.
7. Dùng lại control UI, geometry và motion có sẵn.
8. Kiểm tra lại contract, các nhánh lỗi và chỗ gọi liên quan (kể cả đa màn hình và Classic nếu đụng code dùng chung).

Lần theo luồng đang có trước khi mở thêm nhánh song song.
Sửa giao diện không được làm hỏng an toàn dữ liệu hay ngữ nghĩa backend trừ khi bạn chủ đích đổi chúng.
Chỉ cập nhật docs khi thêm một khái niệm kiến trúc lâu dài hoặc đổi quy ước hiện có.

## Kiểm thử và gỡ lỗi

Test ở đúng chỗ mình sửa: test thuần cho geometry và model, test backend cho validation và lưu file, test runtime cho vòng đời QML và input thật.
Qua bước check cú pháp không có nghĩa là chạy đúng. Khởi động mới ổn không có nghĩa là live reload ổn, và gán tay state không chứng minh chuột/phím đi đúng đường.

Dùng dữ liệu tạm, phiên tách biệt và action vô hại để việc test không làm hỏng cấu hình thật hay đụng vào app bạn đang mở.

Nhớ thử các ca dễ vỡ: hủy giữa chừng, mở-đóng nhanh liên tục, phản hồi cũ về trễ, ghi file lỗi, nguồn biến mất và chuyển màn hình.
Khi sửa vị trí hoặc input, nhớ kiểm tra màn hình chật, nhiều màn hình, đổi scale, fullscreen và work area thật.
Kết quả chạy headless hay nested chỉ phản ánh đúng môi trường đó, không thay thế kiểm tra trên máy thật.

Gỡ lỗi theo đúng vòng sự kiện: kiểm tra sự kiện đầu vào, service đã cập nhật chưa, state chung đúng chưa, UI vẽ gì và action trả về gì.
Đọc log runtime và supervisor để bắt lỗi load, binding, sai kiểu hay vòng đời trước khi đi chỉnh giao diện.
Hình vẽ thấy đúng mà bấm không ăn thì soi lại geometry với input mask.
Để file nháp và ảnh chụp test ngoài thư mục code chính, và ghi lại lệnh đã chạy, kết quả cùng phần chưa test trong issue hoặc PR.

## Hikai và Classic

Hikai và Classic là hai bộ vỏ khác nhau dùng chung phần lõi HakuSpace.
Lớp facade tự điều hướng theo chế độ bạn đang chọn; backend không phụ thuộc vào bộ vỏ nào.
Giữ cấu hình UI của Hikai và Classic tách biệt, trừ khi có chủ đích dùng chung.

Đổi chế độ phải giữ nguyên lựa chọn của bạn, dọn sạch tài nguyên của shell cũ và không để hai bên tranh nhau giữ dịch vụ desktop.
Luôn giữ đường lui khi Hikai không khởi động được. Chỉ những phần sống còn của shell (IPC, chrome và quyền quản lý thông báo) mới chặn vào Hikai; còn lỗi ở service nền sẽ cho shell chạy ở chế độ suy giảm qua `ShellHealth` để tự thử lại, báo trên thanh bar, ghi log lỗi và mở đường quay về Classic trong backend switcher.

Nhắc nhở về tương thích compositor (không phải lỗi) được tách hẳn khỏi trạng thái suy giảm (`degraded`). Trên compositor ưu tiên Classic không có IPC native như LabWC, `ShellHealth.compositorAdvisory` (`hasAdvisory`) chỉ hiện chỉ báo thông tin trên bar và gợi ý về Classic trong backend switcher, không gắn cờ `degraded`, không ghi báo cáo lỗi và không bắn thông báo lỗi nghiêm trọng.
Khi đổi định tuyến hay backend dùng chung, nhớ kiểm tra lại lệnh ở cả hai chế độ.

## Quy tắc viết tài liệu

Giữ bản [tiếng Anh](../hikai.md) và [tiếng Việt](hikai.md) khớp nhau về thứ tự mục và ý nghĩa.
Dùng câu ngắn, đoạn ngắn và ngôn ngữ đời thường. Chỉ dùng dấu gạch ngang ASCII, không dùng en dash hay em dash Unicode.

Không chép danh sách tính năng, bảng thiết lập/token, giá trị mặc định, kích thước, tốc độ animation hay timeout cụ thể vào đây.
Không ghi trạng thái làm dở, roadmap, báo cáo milestone, kết quả test gắn ngày hay ghi chú tương thích tạm thời.
Mấy thứ đó nằm ở code, issue, PR hoặc commit; Git history đã giữ lịch sử phát triển rồi.

Chỉ thêm mục mới khi thật sự có khái niệm kiến trúc mới.
Sửa mục cũ khi quy ước hoặc cách hiểu thay đổi, và giữ link hoạt động khi dời file.
Thêm, đổi tên hay làm lại một tính năng không nên bắt bạn phải ngồi viết lại cả bảng liệt kê trong tài liệu này.

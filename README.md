# Tide

macOS menu bar app: tốc độ mạng thời gian thực, chụp ảnh màn hình, hướng cuộn riêng cho chuột với trackpad, và đổi phím riêng cho từng bàn phím — tất cả gọn trong một icon trên menu bar, không chiếm chỗ ở Dock.

Tạo bởi **Louis Chung**.

![Cửa sổ Settings của Tide](docs/pane-general.png)

## Tính năng

### Tốc độ mạng trên menu bar

- Hiển thị 2 dòng xếp chồng ngay trên menu bar — `↑ 13 KB/s` ở trên, `↓ 1.6 MB/s` ở dưới.
- Chỉ cộng lưu lượng của card mạng vật lý (Wi-Fi/Ethernet, `en*`); bỏ qua loopback và interface ảo (VPN, bridge…) để không đếm trùng.
- Chọn được đơn vị (`B/s` cơ số 1024, `B/s` cơ số 1000, hoặc `bit/s`), nhịp cập nhật (0.5s / 1s / 2s / 5s), và ẩn/hiện riêng từng dòng ↑ ↓.
- Đầu menu hiện **tên nhà mạng + IP công cộng**, dạng `VNPT Corp 14.161.12.83` — đây là IP WAN do ISP cấp, không phải IP LAN. Tra qua API công khai `ipinfo.io` (HTTPS), mỗi lần mở app chỉ gọi 1 lần (lỗi thì thử lại ở lần mở menu kế tiếp). Lưu ý: bước tra cứu này gửi IP công khai của bạn tới `ipinfo.io`.

### Chụp ảnh màn hình

- 3 chức năng ngay trong menu: **Selected Area… / Window… / Full Screen**, kèm phím tắt hiện tại của từng mục (vd. `Selected Area…  ⌃⇧4`).
- Mỗi chức năng có 2 đích **độc lập, dùng song song được**: lưu `.png` vào `~/Desktop` và/hoặc copy vào clipboard. Bật cả hai thì một lần chụp ra cả file lẫn clipboard; chỉ bật Copy thì không sinh file thừa (dùng thẳng `screencapture -c`).
- Chụp xong menu bar nháy **"✓ Saved"**, **"✓ Copied"** hoặc **"✓ Saved & Copied"** kèm tiếng chụp ngắn trong ~1.2s rồi tự trở về hiển thị tốc độ mạng.
- Phím tắt là **toàn cục** — bấm được ở bất kỳ đâu, không cần mở menu Tide trước và không cần quyền Accessibility. Mặc định `⌃⇧3` (Full Screen), `⌃⇧4` (Selected Area), `⌃⇧5` (Window); chọn Control thay vì Command để không đụng phím tắt chụp ảnh sẵn có của macOS.

### Điều khiển màn hình

macOS chỉ cho chỉnh độ sáng của màn hình built-in; với màn hình ngoài, cách duy nhất là với tay lên nút vật lý trên monitor. Tide đưa cả hai vào menu bar.

- Mục **Displays** ở đầu menu có một slider độ sáng cho mỗi màn hình đang cắm, kéo tới đâu màn đổi tới đó. Có từ 2 màn trở lên thì mỗi nhóm slider được ghi tên màn hình phía trên.
- Màn hình ngoài có loa thì có thêm slider **âm lượng**. Slider này chỉ hiện khi monitor thực sự trả lời truy vấn âm lượng — phần lớn màn không có loa, và một thanh trượt chết còn tệ hơn là không có.
- Ba đường điều khiển khác nhau, tự chọn theo từng màn:

| Màn hình | Độ sáng | Âm lượng |
|---|---|---|
| Built-in | API DisplayServices của hệ thống | — |
| Ngoài, hỗ trợ DDC/CI | DDC/CI qua cáp video (VCP `0x10`) | VCP `0x62` |
| Ngoài, không có DDC | làm mờ bằng gamma | — |

- **DDC/CI** là giao thức mà chính menu OSD của monitor dùng, chạy qua cáp video, nên chỉnh từ Tide giống hệt bấm nút trên màn. Hầu hết monitor rời đều hỗ trợ; TV, màn qua hub/KVM rẻ tiền thì thường không.
- Màn không có DDC sẽ rơi về **làm mờ bằng gamma**: hình tối đi nhưng đèn nền vẫn sáng như cũ, nên mất một ít độ tương phản ở vùng tối. Chỉ dùng khi không còn cách nào khác, và chỉ giảm được xuống 25% chứ không tắt hẳn (màn đen thui thì không còn thấy menu để chỉnh lại). Đây cũng là mức sáng duy nhất Tide tự nhớ — macOS đã nhớ độ sáng màn built-in, monitor DDC nhớ trong firmware của nó, còn gamma thì mất sạch mỗi khi thoát app hoặc rút cáp.
- Cắm/rút màn hình thì menu tự cập nhật (chờ 1.5s cho sắp xếp màn hình ổn định rồi mới dò, vì monitor đang khởi động không trả lời DDC).
- Riêng phần slider không cần cấp quyền gì thêm.

### HiDPI, độ phân giải và tần số quét

Dưới các slider, mỗi màn hình có thêm:

- **HiDPI** (chỉ màn ngoài) — vẽ giao diện ở mật độ 2x nên chữ mịn hơn, mà kích thước mọi thứ giữ nguyên. macOS không cho bật HiDPI ở cỡ dùng được trên màn 1080p/1440p, nên Tide tạo một **màn hình ảo** gấp đôi số pixel rồi cho màn thật mirror nó. Màn nào có sẵn mode HiDPI ở đúng cỡ đó thì dùng luôn, không cần màn ảo.
- **Resolution** — các độ phân giải, nhóm theo tỷ lệ khung hình (16:9, 16:10, 4:3…), tỷ lệ đang dùng nằm trên cùng. Màn có tấm nền 3:2 (vd. 2520×1680) khi bật HiDPI có thêm các cỡ 3:2 lấp đầy màn: 1350×900, 1440×960, 1500×1000, 1680×1120, 1800×1200, 1920×1280… — macOS chỉ cho sẵn đúng một cỡ.
- **Refresh Rate** — các tần số quét (Hz) màn hỗ trợ ở độ phân giải hiện tại. Ẩn đi nếu chỉ có một mức.

Vài điều nên biết:

- Bật HiDPI hoặc đổi Hz thì Tide hỏi có giữ không; không trả lời trong 15 giây là tự quay về như cũ, phòng khi màn hoặc cáp không kham nổi và tối đen.
- HiDPI bằng màn ảo chỉ tồn tại khi Tide đang chạy: thoát app là màn về như thường, mở lại hoặc cắm lại màn thì Tide tự bật lại. Độ phân giải và Hz thường thì macOS tự nhớ.
- Khi dùng màn ảo, macOS quyết định tín hiệu ra màn thật và dựa vào độ phân giải "native" mà màn tự khai trong EDID. Có màn khai sai: tấm nền 2520×1680 (3:2) @90Hz nhưng ghi native là 1920×1080 và kích thước 16:9, nên chỉ nhận được 1080p @60Hz. Gặp màn như vậy, Tide đưa cho macOS một bản EDID đã sửa trong lúc dùng màn ảo, và trả lại bản gốc khi thoát hoặc khi về cỡ có sẵn. Không ghi gì vào màn hình; màn tắt khoảng một giây mỗi lần đổi. Chỉ có trên Apple Silicon.
- Tide không ép tín hiệu theo cách khác, vì khi đó con trỏ chuột biến mất trên Apple Silicon.
- HiDPI không thêm pixel cho tấm nền: hình được vẽ gấp đôi rồi thu lại, nên mịn hơn chứ không nét bằng màn Retina thật, và GPU phải làm việc nhiều hơn.
- Không bật được HiDPI bằng màn ảo khi màn đang xoay dọc. `CGVirtualDisplay` là API riêng của macOS; nếu bản macOS sau bỏ nó thì mục HiDPI tự ẩn.

### Cân màu theo màn MacBook

Màn hình ngoài đặt cạnh MacBook thường lệch màu: trắng ngả xanh hoặc ngả vàng, xám đậm nhạt khác nhau. **Match Colors to MacBook…** (dưới mỗi màn hình ngoài trong menu) cho chỉnh màn ngoài tới khi nhìn giống màn MacBook.

- Cả hai màn cùng hiện một thẻ màu mẫu: trắng, 5 mức xám, 6 màu thường gặp. Kéo **Brightness → Warmth → Tint → Midtones** theo thứ tự đó, màn ngoài đổi ngay khi kéo. **Done** để lưu, **Esc** để bỏ, **Reset Colors** rồi **Done** để về màu gốc.
- **MacBook là máy riêng** (vd. màn hình cắm vào Mac mini): mở Tide trên MacBook, chọn **Show Color Reference** để nó hiện thẻ màu mẫu, đặt cạnh màn hình rồi chỉnh trên máy kia.
- Tắt **True Tone** và **Night Shift** trên cả hai máy trước khi cân, vì chúng làm màu trắng đổi theo ánh sáng phòng và giờ trong ngày.
- **Lấy màn ngoài khác làm chuẩn:** khi cắm từ hai màn ngoài trở lên, mục này thành **Match Colors ▸** với lựa chọn **To “tên màn”…**. Nếu màn chuẩn đang dùng profile đã nhập (xem dưới), Tide đặt sẵn Warmth và Tint theo điểm trắng trong profile đó; màn đã cân rồi thì giữ mức cũ. Mức đặt sẵn chỉ là điểm bắt đầu, vì Tide chỉ biết màn kia qua thông số nó tự khai, trừ khi màn đó cũng có profile đo.
- So bằng mắt chứ không đo: máy Mac không có cách nào biết màn hình thật sự phát ra màu gì. Cần chính xác tuyệt đối thì phải dùng thiết bị đo màu.
- Chỉnh bằng gamma, chồng lên profile màu của màn, nên cân được trắng, xám và tương phản, nhưng không làm màn hiện được màu mà tấm nền không có. Mỗi kênh màu chỉ giảm được chứ không tăng, nên chỉnh càng nhiều màn càng tối đi một chút; bù lại bằng Brightness.
- Mỗi màn hình nhớ riêng, menu có dấu ✓ khi đang áp dụng. Chỉ có tác dụng khi Tide đang chạy.

### Nhập profile màu (ICC)

Nếu có file cân màu đo bằng thiết bị cho màn hình ngoài, chọn **Color Profile → Import…** dưới màn đó trong menu.

- Nhận `.icc`, `.icm`, hoặc nguyên file `.zip` mà DisplayCAL xuất ra (bên trong phải có đúng một profile).
- **macOS Default** và profile đã nhập nằm cùng menu, bấm để đổi qua lại. Mỗi màn nhớ profile nhập gần nhất.
- **Leave out the lookup table** (bật sẵn) bỏ bảng LUT 3D, giữ đường cong cân xám và màu gốc đã đo. Muốn dùng nguyên bản thì bỏ chọn rồi nhập lại.
- Profile ghi là của model khác thì Tide hỏi lại trước khi dùng.
- File được chép vào `~/Library/ColorSync/Profiles`. macOS tự nhớ lựa chọn này nên vẫn có tác dụng khi Tide không chạy.
- Chỉnh màu bằng **Match Colors to MacBook…** chồng lên profile. Muốn đúng theo số đo thì **Reset Colors** trước.

### Phím âm lượng cho loa màn hình

Khi chọn output âm thanh là màn hình ngoài, phím tăng/giảm âm lượng trên bàn phím **không làm gì cả** — macOS hiện dấu cấm. Lý do: thiết bị audio của màn hình qua HDMI/DisplayPort thường không có thuộc tính âm lượng nào để hệ thống chỉnh.

- Bật **Volume Keys Control Monitor Speakers** trong Settings → Display, rồi dùng phím tăng/giảm/tắt tiếng như bình thường — Tide bắt phím và chuyển thành lệnh DDC tới monitor.
- Tide chỉ nhận phím khi macOS **thật sự không chỉnh được** output hiện tại (kiểm tra bằng `kAudioDevicePropertyVolumeScalar`). Đổi output về loa máy là phím trả lại cho macOS ngay, không cần tắt gì.
- Bước nhảy 1/16 giống macOS; giữ `⇧⌥` để chỉnh tinh 1/64. Phím tắt tiếng hạ về 0 và nhớ mức cũ, bấm lại thì khôi phục.
- Chọn đúng màn hình theo tên thiết bị audio (màn hình báo tên trùng với tên hiển thị, vd. `HX270S`); nếu không khớp thì chỉ chấp nhận khi có đúng một màn ngoài có loa — thà không nhận phím còn hơn chỉnh nhầm màn.
- Vì phím đã bị Tide nuốt nên macOS không hiện HUD; Tide hiện **HUD riêng** ngay dưới icon menu bar, kèm tên màn hình và thanh mức.
- Cần quyền **Accessibility** (dùng chung với tính năng đảo hướng cuộn).

### Hướng cuộn riêng cho chuột và trackpad

macOS chỉ có **một** công tắc "Natural scrolling" dùng chung cho mọi thiết bị trỏ: chỉnh đúng chiều cho trackpad thì con chuột bị ngược, và ngược lại.

Tide giải quyết bằng cách để nguyên setting của hệ thống cho một thiết bị, rồi đảo chiều thiết bị còn lại:

- Bật **Reverse Scroll Direction**, rồi chọn **Reverse Mouse** và/hoặc **Reverse Trackpad**. Muốn hai thiết bị ngược chiều nhau thì chỉ bật một trong hai.
- Phân biệt chuột với trackpad theo **đúng thiết bị phát ra event** (đọc IORegistry), không dựa vào kiểu event: Magic Mouse cũng gửi scroll dạng pixel y hệt trackpad nên cách nhận diện thông thường sẽ nhầm nó thành trackpad.
- Chỉ đảo trục dọc — trục ngang giữ nguyên cho các gesture vuốt qua lại.
- Cần quyền **Accessibility**; cấp xong là chạy ngay, không phải khởi động lại app.

### Đổi phím riêng cho từng bàn phím

Đổi một phím thành phím khác, ví dụ Caps Lock thành Esc, hay đổi chỗ ⌘ với ⌥ trên bàn phím Windows, mà không ảnh hưởng các bàn phím khác.

- Settings → **Keyboard**: chọn bàn phím ở ô **Keyboard**, bấm **Add Mapping**, rồi chọn phím gốc → phím mới. Danh sách có modifier trái/phải, Esc/Return/Tab/Space/Delete, phím điều hướng, các phím riêng của bàn phím PC (Print Screen, Scroll Lock, Pause, Insert, Menu…), **media và âm lượng** (Play/Pause, Previous/Next Track, Mute, Volume Down/Up, Brightness Down/Up), F1–F19, chữ, số và ký hiệu. Tên phím theo vị trí trên bàn phím US.
- **Bấm phím thay vì tìm trong danh sách:** nút ⌨ cạnh mỗi ô chọn phím, bấm vào rồi bấm phím thật (bấm lại nút để huỷ). Trong lúc chờ, Tide tạm gỡ mapping của chính nó, nên phím đã đổi vẫn được nhận đúng là phím vật lý (Caps Lock đang thành Esc vẫn ra Caps Lock). macOS báo Print Screen/Scroll Lock/Pause với cùng mã như F13/F14/F15, nên Tide chọn theo hãng bàn phím: bàn phím Apple ra F13–F15, bàn phím khác ra Print Screen/Scroll Lock/Pause.
- **Identify:** bấm rồi gõ một phím bất kỳ trên bàn phím muốn chọn, ô **Keyboard** sẽ nhảy tới đúng bàn phím đó — tiện khi tên bàn phím khó nhận ra hoặc có hai cái cùng mẫu.
- **Lock Screen** (nhóm *Actions*, chỉ có ở phía phím đích): gán cho một phím như Pause hay Scroll Lock là thành nút khoá máy, giống Windows+L. Driver chỉ đổi được phím → phím, nên Tide ngầm đổi phím đó thành **F20** rồi tự bắt F20 bằng phím tắt toàn cục (Carbon, không cần quyền) và khoá màn hình ngay. Vì vậy F20 không còn nằm trong danh sách phím, và chỉ bị Tide giữ khi có ít nhất một phím đang gán Lock Screen.
- Phím media/âm lượng chủ yếu để làm **phím đích** (gán Volume Up cho một phím bàn phím đang có). Làm phím gốc cũng được với bàn phím gửi chúng như phím media thật; Tide áp mapping lên cả service media (Consumer Control) riêng của bàn phím, nhưng không đụng tới các thiết bị âm thanh như DAC hay tai nghe.
- Chọn được **All Keyboards**, **Built-in Keyboard** (chỉ hiện khi máy có), **External Keyboards**, hoặc **một bàn phím cụ thể**. Cùng một phím bị đổi ở nhiều chỗ thì chỗ hẹp hơn thắng: bàn phím cụ thể > Built-in/External > All Keyboards. Bàn phím đã có mapping mà đang không kết nối vẫn nằm trong danh sách (nhóm *Not Connected*) để xem hoặc xoá.
- Nhận ra lại đúng bàn phím mỗi lần kết nối bằng `PhysicalDeviceUniqueID` (bàn phím Bluetooth) hoặc số serial; không có thì theo VendorID + ProductID + tên, nên hai bàn phím giống hệt nhau và không có serial sẽ dùng chung mapping. Không dựa riêng vào VendorID/ProductID vì nhiều bàn phím Bluetooth LE báo cả hai bằng 0.
- Đổi phím ngay trong driver bàn phím của macOS (thuộc tính `UserKeyMapping`, cùng cơ chế với `hidutil`), nên **không cần quyền gì**, chạy được cả trong ô mật khẩu (nơi Secure Input chặn mọi event tap), và modifier sau khi đổi hoạt động y như modifier thật. Đổi lại chỉ làm được phím → phím, không phải tổ hợp phím.
- Không đè lên **Modifier Keys** trong System Settings → Keyboard: macOS lưu cái đó ở một thuộc tính khác.
- Mapping mất khi bàn phím ngắt kết nối (Bluetooth sau khi máy ngủ, USB rút ra cắm lại), nên Tide theo dõi và tự áp lại. Thoát Tide thì mọi phím trở lại bình thường.

### Âm thanh khi copy

- Bật **Play Sound When Copying (⌘C)** trong Settings → General: mỗi lần ⌘C copy được thứ gì đó, Tide phát một âm thanh ngắn. Chọn âm ở ô **Sound** (các âm cảnh báo có sẵn của macOS, mặc định *Pop*); chọn là nghe thử luôn.
- Chỉ kêu khi clipboard **thật sự thay đổi** trong ~0,5 giây sau ⌘C, nên bấm ⌘C mà không chọn gì thì im lặng. ⌘⇧C, ⌥⌘C, ⌃⌘C và ⌘C lặp lại do giữ phím không tính. Nhận ⌘C theo ký tự chứ không theo vị trí phím, nên đúng cả với layout Dvorak.
- Tide chỉ nghe phím, không chặn hay sửa phím nào. Cần quyền **Accessibility** (dùng chung với đảo hướng cuộn và phím âm lượng).

### Khác

- **Launch at Login** — tự khởi động cùng macOS (chỉ hoạt động khi chạy từ bản `.app` đã đóng gói).
- **Tự động cập nhật** — mỗi lần mở app tự kiểm tra ngầm bản mới trên GitHub Releases (im lặng nếu đã mới nhất); có bản mới thì hỏi cài luôn: tải `.zip` của release, giải nén, thay thế `/Applications/Tide.app` rồi tự khởi động lại. Kiểm tra thủ công bằng nút **Check for Updates…** trong Settings → General.
- Không có icon ở Dock (`LSUIElement`), chỉ nằm trên menu bar — trừ lúc cửa sổ Settings đang mở, khi đó app hiện ở Dock và ⌘-Tab như app bình thường, đóng cửa sổ là ẩn lại. Nếu Dock vẫn còn icon Tide sau khi đóng Settings thì đó là mục **recent apps** của macOS (Dock ghi lại mọi app từng chạy ở foreground, app không tự gỡ được): tắt "Show suggested and recent apps in Dock" trong System Settings → Desktop & Dock.

## Cửa sổ Settings

Dạng sidebar-tabs giống System Settings, chia theo chức năng. Mỗi nhóm có nút **Restore Defaults** riêng, không ảnh hưởng các nhóm khác.

**General** — Launch at Login, phiên bản và **Check for Updates…**, cùng công tắc âm thanh khi copy (kèm ô chọn âm và dòng trạng thái cho biết đang chạy hay còn chờ quyền).

**Screenshot** — mỗi chức năng một dòng, gồm đủ 2 checkbox Save/Copy (không cho tắt cả hai cùng lúc) và ô phím tắt của chính nó: bấm vào ô để ghi tổ hợp mới, Esc để huỷ, Delete để xoá.

![Pane Screenshot](docs/pane-screenshot.png)

**Display** — công tắc cho phím âm lượng điều khiển loa màn hình ngoài, kèm dòng trạng thái cho biết đang chạy hay còn chờ quyền. Các slider độ sáng/âm lượng nằm trong menu bar chứ không ở đây.

![Pane Display](docs/pane-display.png)

**Speed Meter** — bật/tắt hiển thị tốc độ, chọn dòng ↑ ↓, đơn vị và nhịp cập nhật.

![Pane Speed Meter](docs/pane-speed-meter.png)

**Scrolling** — đảo hướng cuộn riêng cho chuột và trackpad, kèm dòng trạng thái cho biết đang chạy hay còn chờ quyền.

![Pane Scrolling](docs/pane-scrolling.png)

**Keyboard** — công tắc **Remap Keys**, ô chọn bàn phím (kèm số mapping của từng mục) với nút **Identify**, danh sách mapping (mỗi dòng: phím gốc → phím mới, mỗi bên có nút ⌨ để chọn bằng cách bấm phím, nút ⊖ để xoá) và dòng trạng thái cạnh nút **Add Mapping**. Đổi gì áp dụng ngay. Pane này không có Restore Defaults: xoá từng dòng, hoặc tắt Remap Keys để tạm ngưng tất cả.

## Cài đặt

1. Tải `Tide-vX.Y.Z.zip` ở [releases/latest](https://github.com/tuchung95/Tide/releases/latest).
2. Giải nén và kéo `Tide.app` vào `/Applications`.
3. Lần đầu mở: app ký bằng certificate tự tạo (không notarize) nên Gatekeeper sẽ chặn — chuột phải vào app → **Open** → **Open** lần nữa.

Yêu cầu macOS 13 (Ventura) trở lên.

## Quyền cần cấp

| Quyền | Dùng cho | Khi nào hỏi |
|---|---|---|
| **Screen Recording** | Chụp ảnh màn hình | Lần chụp đầu tiên |
| **Accessibility** | Đảo hướng cuộn theo thiết bị; bắt phím âm lượng cho loa màn hình; nghe ⌘C để phát âm thanh khi copy | Khi bật Reverse Scroll Direction, Volume Keys Control Monitor Speakers hoặc Play Sound When Copying |

Đổi phím (pane Keyboard) không cần quyền nào.

Nếu System Settings đã hiện Tide được bật mà app vẫn báo thiếu quyền: tắt rồi bật lại mục Tide trong danh sách. macOS gắn quyền theo chữ ký của bản build, nên một entry cũ vẫn nằm trong danh sách nhưng không còn hiệu lực — chi tiết và cách chẩn đoán ở mục [Chữ ký và quyền hệ thống](#chữ-ký-và-quyền-hệ-thống).

## Build từ source

Cần Xcode Command Line Tools (có `swiftc`, `codesign`), **không cần** Xcode.app đầy đủ.

```bash
# Build + ký + cài đè vào /Applications + publish GitHub Release
./Scripts/build_app.sh

# Chỉ build + cài local, giữ nguyên version, không publish
SKIP_RELEASE=1 ./Scripts/build_app.sh
```

Script compile thẳng bằng `swiftc` (SwiftPM cần SDK path chỉ có trong Xcode.app đầy đủ), tự tăng patch version trong `Resources/VERSION`, đóng gói `Tide.app`, rồi ký bằng certificate `Tide Local Dev` dùng chung (xem bên dưới). Build local (`SKIP_RELEASE=1`) không có certificate thì rơi về ký ad-hoc; build release thì **bị chặn** — không bao giờ publish một bản ký sai chữ ký.

Trang Releases chỉ giữ đúng bản mới nhất: publish xong, script tự xoá mọi release cũ hơn kèm tag của chúng.

## Chữ ký và quyền hệ thống

macOS lưu quyền Screen Recording / Accessibility theo *designated requirement* của app: `identifier "com.tide.menubar" and certificate leaf = H"<SHA-1 của certificate>"`. Hệ quả:

- Ký ad-hoc (`--sign -`): requirement gắn vào hash của binary → mỗi lần rebuild là một app "mới", quyền mất.
- Ký bằng certificate tự tạo: requirement gắn vào certificate → rebuild bao nhiêu lần vẫn giữ quyền, **miễn là cùng một certificate**.
- Hai máy mỗi máy tự tạo một `Tide Local Dev` riêng → tên giống nhưng hash khác. Release build từ máy A auto-update sang máy B sẽ làm B mất toàn bộ quyền, dù System Settings vẫn hiện Tide đang được bật.

Vì vậy **toàn bộ máy build phải dùng chung một certificate**, hash được pin ở `SIGNING_LEAF` trong `Scripts/build_app.sh`. Script chọn identity theo hash (không theo tên) và kiểm tra lại requirement sau khi ký. Phía nhận, `UpdateInstaller` từ chối cài bản cập nhật không cùng chữ ký với bản đang chạy, thay vì âm thầm phá quyền.

### Thêm một máy build mới

Trên máy đã có certificate (máy gốc), export cả private key ra `.p12`:

```bash
security export -k login.keychain -t identities -f pkcs12 -o ~/Desktop/TideLocalDev.p12
# nhập mật khẩu bảo vệ file khi được hỏi
```

Chuyển file sang máy mới (AirDrop, không commit vào repo), rồi import và cho `codesign` được dùng key:

```bash
security import ~/Desktop/TideLocalDev.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
security find-identity -v -p codesigning   # phải thấy đúng hash F2D442D0862958C0C6F721448F0E9F7BEC83D768
```

Nếu máy mới trước đó đã tự tạo một `Tide Local Dev` khác, xoá nó đi trong Keychain Access để tránh lẫn; các quyền đã cấp cho bản ký bằng cert cũ trên máy đó sẽ phải cấp lại **một lần** (`tccutil reset ScreenCapture com.tide.menubar; tccutil reset Accessibility com.tide.menubar`, rồi bật lại từ prompt của app).

### Nếu quyền đã cấp mà app vẫn hỏi lại

So requirement của bản đang cài với entry TCC:

```bash
codesign -d -r- /Applications/Tide.app
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
  "select service, auth_value, hex(csreq) from access where client='com.tide.menubar';"
```

20 byte cuối của `csreq` là hash certificate mà TCC đang mong đợi. Khác với `certificate leaf` của app → app đang cài được ký bằng cert khác: build lại bằng cert chung (`SKIP_RELEASE=1 ./Scripts/build_app.sh`) hoặc `tccutil reset` rồi cấp lại.

Gatekeeper vẫn chặn lần mở đầu vì certificate tự tạo không được Apple notarize (chuột phải → Open). Muốn bỏ bước này cần Apple Developer ID + notarization (tài khoản Apple Developer trả phí); cách pin certificate ở trên vẫn đúng y như vậy với Developer ID, chỉ đổi hash.

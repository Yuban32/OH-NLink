---
title: 方案设计
date: 2026-11-29
status: 已评审通过
source: Phase 1 规划会话（用户批准）
owner: OH-NLink 项目
---

# 方案设计（Phase 1）

## 1. 连接原理与流程

尼康 Z 系列"连接至智能设备(Wi-Fi)"模式下：相机作为 AP（SSID 形如 `NIKON_Z50_2_XXXXX`，需密码），手机接入后相机网关因机型/固件而异（Z50II 实测 `192.168.50.1`，老机型常为 `192.168.125.1`），在网关地址 TCP **15740** 端口提供 PTP/IP 服务（命令通道）与事件通道（docs/03 记录 #2）。

```
用户开启相机 Wi-Fi → 系统设置连接相机 AP（向导引导）
→ App 候选地址逐一建立（连接即探测，TCP 15740）
→ PTP/IP 握手：InitCommandRequest(GUID+设备名) → InitCommandAck
→ 第二条 TCP 连接发送 InitEventRequest → InitEventAck（事件通道建立）
→ GetDeviceInfo（记录 OperationsSupported/DevicePropsSupported，运行时发现能力）
→ OpenSession(1) → 进入 Ready
```

关键设计决策：

- **候选地址策略**：DHCP 网关（两种字节序解释）→ 本机 IP 推导同网段 `.1` 网关 → 固定 `192.168.125.1` 兜底，逐一尝试
- **连接即探测**（不做"探测连接→断开→重连"）：相机 PTP/IP 为单连接服务，探测连接断开后立即重连会被拒绝（docs/03 记录 #2）
- **不尝试程序化连接相机 AP**（受权限/系统能力限制），向导引导用户到系统设置连接；合规、稳妥
- **探测不依赖 SSID**（TCP 连通性为主），避免位置权限依赖（权限最小化）
- **GUID**：`cryptoFramework` 随机生成一次，连同相机型号记忆在 Preferences

## 2. 协议栈设计（core/ptp）

全部多字节字段小端序。分层：

- `PacketCodec`：ArrayBuffer ↔ 包结构（读/写字节流），纯逻辑可单测
- `PtpSession`：事务 id 自增、请求-响应匹配（按 transactionId）、数据段组装（DataStart/Data/DataEnd）、命令串行队列（同一会话同时只允许一个未完成事务——尼康设备行为如此）
- `CameraClient`：业务语义 API（`getDeviceInfo()`、`openSession()`、`capture()`、`getThumb(handle)`、`getObject(handle)`、`getObjectPartial(handle,offset,len)`、`getLiveViewFrame()`、`afDrive()`、`getProp(code)` 等），事件回调订阅

常量定义集中在 `PtpConstants.ets` 与 `NikonVendor.ets`；详见 [03-ptp-protocol-notes.md](./03-ptp-protocol-notes.md)。

合规注记：PTP 是 ISO 15740 公开标准，PTP/IP 为公开协议；本应用仅基于公开标准协议实现互操作，不逆向、不复刻任何厂商私有/加密协议（BLE 配对协议已永久排除）。

## 3. 传输层抽象（core/transport）

```ts
interface ICameraTransport {
  readonly kind: TransportKind;            // WIFI / USB
  connect(target: CameraTarget): Promise<void>;
  disconnect(): Promise<void>;
  send(data: ArrayBuffer): Promise<void>;
  onData(cb: (data: ArrayBuffer) => void): void;
  onClosed(cb: () => void): void;
}
```

- `WifiTransport`：基于 `@kit.NetworkKit` 的 `socket.TCPSocket`，双连接（命令 + 事件）；读循环拼接 TCP 粘包（按包长度字段切分）
- `TransportFactory`：按 kind 构造，Phase 2 增加 `UsbTransport` 而不动上层

## 4. 连接状态机（core/camera/CameraConnection）

`@ObservedV2` 单例，状态 `@Trace`：

```
Idle → WaitingWifi(未接入相机AP) → Probing(TCP探测) → Handshaking(PTP握手) → Ready
Ready ⇄ LiveViewActive；任意态 → Reconnecting（断线自动重试3次退避）→ Error(reason)
```

- 事件通道事件（ObjectAdded/CaptureComplete）经 `CameraConnection` 分发给遥控/影库模块
- 生命周期：`EntryAbility.onForeground` 恢复/重连并恢复取景，`onBackground` 暂停取景流（保持 socket，若被系统冻结则依赖重连）；`aboutToDisappear` 时 CloseSession

## 5. 页面导航结构（Navigation + Tabs，根 `pages/Index.ets`）

Phase 1 UI 重构后为"悬浮页签 + 推入子页"两层结构（无独立首页路由）：

**主层（Navigation NavBar 内 Tabs，悬浮胶囊页签栏）**

| 页签 | 文件 | 内容 |
|---|---|---|
| 拍摄 / 连接向导（tab0，随连接状态切换文案） | `pages/RemoteControlPage.ets` / `pages/ConnectWizardPage.ets` | 连接前显示三步图文向导（相机菜单路径 → 连接 → 自动探测），连接后自动切为取景遥控页：取景流 + 顶部参数只读条（光圈/快门/ISO/EV）+ 点按取景区触发 AfDrive + 快门 |
| 影库 | `pages/GalleryPage.ets` | 缩略图网格（LazyForEach + IDataSource + 串行取图队列，最新优先排序）、多选批量下载→保存到用户目录、点击格子压栈进入相册式全屏预览页 |
| 设置 | `pages/SettingsPage.ets` | 连接状态卡（含断开按钮）、相机信息/相机地址/取景帧率/大图预览质量/关于入口、图片下载位置只读行、调试日志与跳过 RAW 开关 |

**子层（系统路由表 `resources/base/profile/router_map.json`，NavDestination 推入）**

| 路由名 | 文件 | 内容 |
|---|---|---|
| CameraInfo | `pages/CameraInfoPage.ets` | 型号/序列号/固件/电量/存储容量（基本信息 + 电池与存储两分组） |
| ConnAddr | `pages/ConnAddrPage.ets` | 调试用优先连接地址（IP:端口，注明修改在下次连接生效） |
| LiveViewFps | `pages/LiveViewFpsPage.ets` | 取景帧率档位单选：省电 10 / 标准 15 / 流畅 24 |
| PhotoPreview | `pages/PhotoPreviewPage.ets` | 相册式全屏预览：Swiper 切页 + 双击/捏合/平移手势、四档质量渐进加载、「查看原图」升级与 ↓ 单张保存 |
| PreviewQuality | `pages/PreviewQualityPage.ets` | 大图预览质量档位单选：低 / 中（默认）/ 高 / 原图 |
| About | `pages/AboutPage.ets` | 关于镜桥 LensBridge、内部预览版声明 |

- 页签栏形态：`Tabs.barOverlap(true) + barFloatingStyle`（悬浮胶囊居中沉底，四周 28vp 边距）；可滚动内容底部预留 `FLOATING_BAR_CLEARANCE`（96vp，`ConnStateUi.ets`）避免被胶囊遮挡
- Navigation 设置 `.hideTitleBar(true).hideToolBar(true)` 消除 NavBar 内 Free 模式空标题栏/工具栏各 56vp 的隐性预留（详见 `03-ptp-protocol-notes.md` §7 记录 #10）
- **不要**对窗口调用 `setWindowLayoutFullScreen(true)`：会使窗口顶入状态栏，导致推入子页 TitleBar、拍摄页参数条渲染进状态栏区域（安全区失效，实测回归，已移除）
- 平板适配：`GridRow`/断点，遥控页在宽屏（md/lg）改为"取景区 + 右侧控制栏"两栏；影库列数随断点 3→6（Phase 2）
- 深色模式：颜色全部走 `resources/base/element/color.json` + `dark/element/color.json`（Phase 2）

## 6. 实时取景引擎（core/camera/LiveViewEngine）

- 循环：`GetLiveViewImage` → 返回 buffer 中定位 JPEG SOI（`0xFF 0xD8`）截掉头部 → `image.createImageSource` 解码为 `PixelMap` → `@Trace` 更新 → `Image(pixelMap)` 显示
- 帧控：固定节拍循环（默认 ~15fps，设置可调 10/15/24），上一帧未处理完则丢帧；`ImageSource` 每帧新建并在解码后 `release()`，PixelMap 滚动复用释放
- 退出遥控页/`onBackground` 必须停流（aboutToDisappear 里 `EndLiveView`）
- 若真机帧率或延迟不达标，优化路径为 XComponent + NDK 解码（Phase 2）

## 7. 影库、预览与下载（core/camera/ObjectStore + DownloadTask + util/PhotoSaver）

- 列表：`GetStorageIDs` → `GetObjectHandles(storageId, 0, 0)` → 逐个 `GetObjectInfo`（文件名/格式/大小/时间；ObjectFormat：JPEG `0x3801`、NEF `0x3000`、MP4 `0x300D`）；排序=拍摄时间新→旧，日期缺失/同刻以对象句柄新→旧兜底（尼康句柄随拍摄单调递增）
- 缩略图：`GetThumb`，内存 LRU（上限 96 张 PixelMap，`Map` 手写）；解码 ≤512px 有界降采样（`decodeCapped`，仅缩小不放大，防内嵌小缩略图被拉伸发糊）
- 下载：JPEG 直接 `GetObject`；大文件（NEF/MP4）用 `GetPartialObject(offset, len)` 分块（256KB）循环 + 进度回调 + 可取消，落盘到 `context.cacheDir` 临时文件
- 大图预览：点击格子压栈 `PhotoPreview`（相册式全屏：Swiper 切页、双击 1x↔2.5x、捏合 1–5x、放大后平移钳位、单击切换沉浸 chrome）；质量四档——低（复用网格缩略图秒开，不下载原图）/ 中（≤1440px，默认）/ 高（屏幕物理像素）/ 原图（全分辨率），设置子页 `PreviewQuality` 可选；渐进加载（缩略图秒显 → 按档位解码替换）+ 相邻页串行预取 + 预览 LRU 容量 3
- 保存到用户目录（`util/PhotoSaver`，记录 #20 重写）：`DocumentViewPicker.select()` + `DocumentSelectMode.FOLDER`（`maxSelectNumber=1`）由用户选定保存目录，`fileIo` fd 级拷贝写入，重名自动 `' (n)'` 后缀；成功后删除 cache 临时文件，toast 报计数与目录名。**目录授权为临时授权**（`FILE_ACCESS_PERSIST` 受限权限三方不可用，应用/设备重启失效）：URI+目录名存偏好仅同会话复用，`probeDir`（`openSync` 只读探测）失效即清偏好自动重弹选择器；用户取消选择=本次不保存、文件保留缓存。NEF/MP4 因 `photoAccessHelper` 图库入库不支持改走此路径（JPEG 统一行为）
- 保存位置：设置页「文件保存位置」卡片展示当前目录名、点击可重选（重新授权）
- 下载完成后发送 `DeleteObject` 可选（设置开关，默认关；UI 二次确认）

## 8. 状态管理与 ArkTS 合规

- 新代码一律 V2：`@ObservedV2` + `@Trace`（模型类）、`@Local`（页面局部）、单例经模块导出共享；不用 `@Provide/@Consume` 跨层
- 严禁 `any`/`unknown`/`as` 断言/动态属性访问；字节解析用 `DataView`/`Uint8Array` + `number`；枚举用 `enum`/常量对象
- 异步全部 `Promise`/`async`；TCPSocket 回调在主线程 event loop，可直接更新 `@Trace` 字段

## 9. 权限与资源

`entry/src/main/module.json5` `requestPermissions`：

| 权限 | 级别 | 用途 |
|---|---|---|
| `ohos.permission.INTERNET` | system_grant | 与相机建立 TCP 连接 |
| `ohos.permission.GET_WIFI_INFO` | system_grant | 判断 Wi-Fi 连接状态 |
| `ohos.permission.GET_NETWORK_INFO` | system_grant | 网络可达性判断 |
| `ohos.permission.ACCELEROMETER` | system_grant | 拍摄页横竖屏旋转检测 |

合规原则：**权限最小化**。不申请位置权限（探测不依赖 SSID）、不申请蓝牙权限（BLE 已排除）、不申请后台网络类权限；保存目录经 `DocumentViewPicker` 用户临时授权，无常驻媒体权限（`WRITE_IMAGEVIDEO` 已随记录 #20 保存重构移除）。

资源规范：
- `base/element/string.json`（中文为准）；新增颜色、向导步骤图标（SymbolGlyph/自绘优先）
- **向导示意图必须自绘**，禁止使用官方应用截图或官方素材
- App 图标原创设计（Phase 1 末替换模板图标）
- 应用名资源：`AppScope/resources/base/element/string.json` 的 app label 与 `entry` 的 `EntryAbility_label` 均为「镜桥」

## 10. SDK 版本兼容

- `targetSdkVersion` 保持 `26.0.0`；`compatibleSdkVersion` 下调为覆盖 HarmonyOS 6.1.0（Mate 60 Pro）的档位
- 所使用 API（socket/wifiManager/image/photoAccessHelper/Navigation/V2 状态管理）均为 API 12+ 可用，下调无代码影响

---
title: PTP/IP 协议参考
date: 2026-11-29
status: 活文档（Z50II 联调后回填实测记录，追加不改写）
source: Phase 1 规划会话；实现时以运行时 GetDeviceInfo 能力发现为准
owner: OH-NLink 项目
---

# PTP/IP 协议参考笔记

> 本文档是协议实现的单一事实来源。标注"待验证"的厂商扩展项必须在 Z50II 真机上验证后，以"追加实测记录块"方式回填，不改写历史结论。

## 1. 网络形态

- 相机"连接至智能设备(Wi-Fi)"模式：相机为 AP，SSID 形如 `Z 50_XXXXXXX`，WPA2 密码在相机屏幕显示
- 手机接入后通常获得 `192.168.125.2`，相机网关为 `192.168.125.1`
- PTP/IP 服务端口：TCP **15740**（命令通道）；事件通道为第二条 TCP 连接（同一端口）

## 2. PTP/IP 包格式

通用包结构：`uint32 length（含本字段）+ uint32 packetType + payload`，全部**小端序**
（ISO 15740 / libgphoto2 `ptpip.c`；2026-11-29 修正 packetType 为 u32，早期误记为 u16，见 §7 记录 #3）。

### 包类型常量

| 类型码 | 名称 | payload 摘要 |
|---|---|---|
| `0x0001` | InitCommandRequest | 16 字节 GUID + UTF-16LE 设备名（'\0' 结尾）+ uint32 支持版本（0x00010000） |
| `0x0002` | InitCommandAck | uint32 连接号 + UTF-16LE 相机名 + uint32 支持版本 |
| `0x0003` | InitEventRequest | uint32 连接号（来自 InitCommandAck） |
| `0x0004` | InitEventAck | 无 |
| `0x0005` | InitFail | uint32 错误码（相机拒绝握手/事件通道时发送） |
| `0x0006` | OperationRequest | uint16 opCode + uint32 transactionId + 最多 5 个 uint32 参数 |
| `0x0007` | OperationResponse | uint16 responseCode + uint32 transactionId + 参数 |
| `0x0008` | Event | uint16 eventCode + uint32 transactionId + 参数（事件码见下文） |
| `0x0009` | DataStart | uint32 transactionId + uint64 总长度 |
| `0x000A` | Data | uint32 transactionId + 数据块 |
| `0x000B` | Cancel | uint32 transactionId + uint16 reason + uint32 保留 |
| `0x000C` | DataEnd | uint32 transactionId + 尾部数据（无 u64 长度字段） |
| `0x000D` | ProbeRequest | 无（保活探测） |
| `0x000E` | ProbeResponse | 无 |

### 事件码（Event payload：uint16 eventCode + uint32 transactionId + 参数）

| 事件码 | 名称 | 处理 |
|---|---|---|
| `0x4002` | ObjectAdded | 拍照完成 → 触发对象入库/回显 |
| `0x4006` | DevicePropChanged | 刷新参数只读条 |
| `0x400D` | CaptureComplete | 拍摄完成提示 |
| `0x4013` | StoreFull | 存储满提示 |
| 其余 | — | 记录日志并忽略 |

## 3. 标准 PTP 操作（ISO 15740）

| 操作码 | 名称 | 用途 |
|---|---|---|
| `0x1001` | GetDeviceInfo | 能力发现（OperationsSupported/DevicePropsSupported/型号/序列号/固件） |
| `0x1002` | OpenSession | 打开会话（sessionId=1） |
| `0x1003` | CloseSession | 关闭会话 |
| `0x1004` | GetStorageIDs | 存储桶列表 |
| `0x1005` | GetStorageInfo | 存储容量 |
| `0x1007` | GetObjectHandles | 对象句柄列表 |
| `0x1008` | GetObjectInfo | 对象元数据（文件名/格式/大小/时间） |
| `0x1009` | GetObject | 整对象下载 |
| `0x100A` | GetThumb | 缩略图 |
| `0x100E` | InitiateCapture | 拍摄 |
| `0x1014` | GetDevicePropDesc | 属性描述（含可选值枚举） |
| `0x1015` | GetDevicePropValue | 读属性值 |
| `0x1016` | SetDevicePropValue | 写属性值（Phase 2） |
| `0x101B` | GetPartialObject | 分块下载（offset/length uint32） |

## 4. 标准设备属性

| 属性码 | 名称 | 用途 |
|---|---|---|
| `0x5001` | BatteryLevel | 电量 |
| `0x5007` | FNumber | 光圈（只读展示） |
| `0x500D` | ExposureTime | 快门时间（只读展示） |
| `0x500F` | ExposureIndex | ISO（只读展示） |
| `0x500E` | ExposureProgramMode | 曝光模式 |
| `0x5005` | WhiteBalance | 白平衡 |

EV 等尼康私有属性：真机验证 GetDeviceInfo 的 DevicePropsSupported 后补充进常量表。

## 5. 尼康厂商扩展（Z50II V1.11 USB 实测已回填，PTP/IP 待联调）

> 语义映射依据 digiCamControl / libgphoto2 开源实现；广播状态为 Z50II V1.11 经 USB(WPD/MTP) 实测（§7 记录 #1）。运行时以 GetDeviceInfo 返回的 OperationsSupported 为准做能力匹配。

| 操作码 | 名称 | 预期用途 | Z50II 广播 | 备注 |
|---|---|---|---|---|
| `0x9200` | StartLiveView | 开启实时取景 | ✗ 未广播 | 尼康惯例不广播但通常可执行（digiCamControl 同策略，不做 hasOp 门控）；PTP/IP 通道待实测 |
| `0x9201` | EndLiveView | 关闭实时取景 | ✓ | |
| `0x9202` | GetLiveViewImage | 取一帧取景 JPEG | ✓ | 返回数据含头部，需定位 SOI `0xFF 0xD8` 截取 |
| `0x9203` | MfDrive | 手动对焦驱动（近/远，步数） | ✓ | Phase 2 |
| `0x9204` | ChangeAfArea | 改变对焦区域 | ✓ | Phase 2 候选；注意：不是 AfDrive |
| `0x90C1` | AfDrive | 点按对焦（自动对焦驱动） | ✓ | |
| `0x90C0` | InitiateCaptureRecInSdram | 实时取景中拍摄（暂存 SDRAM） | ✓ | |

拍摄策略：Ready 态优先 `InitiateCapture 0x100E`；LiveView 态用 `0x90C0`（已广播，hasOp 门控通过）。

## 6. 实现要点

- **字节序：PTP/IP 帧头与 PTP 数据集全部小端**（Z50II USB 实测确认，§7 记录 #1；docs/02 §2 的判断正确，早期代码曾误用大端已修复）
- **PTP String**：`u8 字符数（含结尾 null）+ N × UTF-16LE 码元`（如 "DSC_0005.JPG" → 0x0D + 12 字符 + null = 26 字节；纯 ASCII 时每字符 2 字节）
- **PTP/IP InitCommandAck 设备名**：UTF-16LE null 结尾（**不是** PTP-STR 格式，无 u8 长度前缀），末尾 4 字节为协议版本
- **DevicePropDesc（数值型）**：含**两个**值（default + current），getset 后依次读取；枚举 Form 的 count 为 **u16**（非 u32）
- 事务串行：同一会话同时只允许一个未完成事务（尼康设备行为）
- TCP 粘包：按包长度字段切分拼接
- 数据段组装：DataStart（总长）→ Data* → DataEnd；随后 OperationResponse 按 transactionId 匹配
- 大文件：GetPartialObject 256KB 分块循环 + 进度回调 + 可取消
- 取景帧：buffer 定位 SOI `0xFF 0xD8`，截去头部后交给 ImageKit 解码

## 7. 实测记录（联调后追加）

### 记录 #1：Z50II V1.11 USB(WPD/MTP) 协议探测（2026-11-29，PC 侧只读探测）

- 机型/固件：Nikon Z50_2（Z50II），V1.11，Serial `...08157741`；VendorExtDesc `Microsoft.com/DeviceServices: 1.0`（MTP 模式）
- 方式：PC 经 WPD MTP 扩展只读探测（GetDeviceInfo/OpenSession/GetStorageInfo/GetObjectHandles/GetObjectInfo/GetDevicePropDesc，无拍摄/取景/写操作）
- **字节序裁决：数据集为小端**——BE 解析跑飞（runs off buffer），LE 解析 `left=0` 全字段吻合（std_ver=100、`64 00`）
- GetDeviceInfo：ops 136 个 / events 26 个 / props 21 个（§5 表已回填广播状态；0x9200、0x910A 未广播，0x90C0/0x90C1/0x9201–0x9204 已广播）
- 存储：单存储 0x00010001（SD ~127.97GB，`NIKON Z50_2 [Slot 1]`，剩余 3662 张额度）；GetObjectHandles 311 对象（150 张 JPEG）
- ObjectInfo 字节级验证（DSC_0005.JPG，146B / DCIM 文件夹 130B，均精确解到 `left=0`）：
  固定段 52B（见 §6）；thumb 0x3808 10729B **160×120**；image **5568×3712**（Z50II 满分辨率）；parent=0x11190000；日期 `20261114T142728`（`YYYYMMDDThhmmss`）
- DevicePropDesc：**两个值**（default+current）+ 枚举 count **u16** 字节级确认（FNumber 17、ExposureTime 52、EV 31、ISO 28）
- 单位标度实测：FNumber ×100（350=f/3.5）；ExposureTime 0.1ms 单位（333=1/30s）；ExposureIndex ×1（100=ISO100）；ExposureBias INT16 ×0.001EV（-5000..+5000，31 值 1/3 档）；BatteryLevel 1–100% Range
- OpenSession 返回 0x201E（WPD 驱动已持有会话，探测不 CloseSession）
- **待 PTP/IP 联调项**：0x9200 在 Wi-Fi 通道是否广播/可执行、GetLiveViewImage 帧结构（SOI 偏移）、InitCommandAck 实际字节、0x90C0 LiveView 态拍摄时序
- hilog 摘要：不适用（PC 侧探测，无手机侧日志）

### 记录 #2：Z50II V1.11 PTP/IP 联调（2026-11-29，HarmonyOS 真机）

- 环境：相机"连接至智能设备"AP 模式（SSID `NIKON_Z50_2_57741`），手机接入后 wlan0=`192.168.50.4/24`，相机网关 `192.168.50.1`（ping 23ms TTL64 可达）
- **TCP 15740 开放**：探测 connect 成功（≈80ms 建立完成），确认 Z50II 智能 AP 模式提供标准 PTP/IP 端口
- **单连接行为**：探测连接断开后 ~1ms 内发起的第二次连接被拒（~7ms 失败，疑 ECONNREFUSED）——尼康 PTP/IP 服务为单连接，不接受"探测→断开→立即重连"；已改为**连接即探测**（候选逐一直接建立完整链路，删除 NetProbe 探测类）
- **网段与早期假设不符**：非 `192.168.125.x` 而是 `192.168.50.x`；候选策略改为 DHCP 网关/本机 IP 推导优先，`192.168.125.1` 仅作老机型兜底
- **错误对象格式化**：运行时 socket 拒绝为普通对象（非 Error 实例），`String(e)` 输出 `[object Object]` 丢失错误码；新增 `Logger.errText()` 提取 code/message
- 待验证：修复后完整握手（InitCommandRequest/Ack → 事件通道 → GetDeviceInfo → OpenSession）与取景/拍摄
- hilog 摘要：`状态 → 2(Probing)` → probe(125.1) 1.5s 超时 → probe(50.1) 成功 → `状态 → 3(Handshaking)` → 二次连接 ~7ms 被拒 → `状态 → 7(Error, [object Object])`；相机侧同时提示"无法连接"

### 记录 #3：PTP/IP 帧格式纠错 + 重连状态机修复（2026-11-29 深夜，联调第 2 轮）

- **触发**：23:11 日志——TCP 15740 建立成功后 ~30ms 被对端关闭（`closed by peer, recvLen:0`），握手无响应
- **根因（帧格式三类错误；PTP/IP 帧层不经 USB，此前从未被真机验证）**：
  1. packetType 字段宽度：标准为 **u32**（ISO 15740 / libgphoto2 ptpip.c），旧实现为 u16 → 相机把 GUID 前两字节读入类型字段 → 非法类型 → 关闭连接（§2 已修正）
  2. 类型常量错误：ProbeRequest `0x0000→0x000D`、ProbeResponse `0x0005→0x000E`、Event `0x0004→0x0008`（与 InitEventAck 冲突）、Cancel `0x4001→0x000B`（误入事件码空间）；新增 InitFail `0x0005`
  3. DataEnd 解码多读一个不存在的 u64 长度 → 丢最后 8 字节；已改为 txid + 尾部数据
- **重连状态机两处竞态（23:11/23:12 日志）**：establish 失败也写 lastHost（重连锁死在兜底 192.168.125.1）；握手阶段断线误触发 reconnectFlow 与候选循环并发争抢状态 → 修复：lastHost 仅握手成功后更新；onSessionClosed 仅 Ready/LiveViewActive 触发重连；重连改"上次成功地址优先 + 重新发现候选"
- **23:11 时手机网关为 192.168.1.1**（getIpInfo 实测），非相机 AP 网段——当时手机不在相机 Wi-Fi 上，192.168.1.1:15740 accept-then-close 的对端身份未确认（疑家用路由器 SYN 代理行为）；复测前手机已在相机 AP（192.168.50.4/24，ARP 确认 192.168.50.1 在线）
- 新增诊断日志：InitCommandRequest 十六进制（info）、InitFail 错误码（warn）、未知包类型（warn）
- 待验证：u32 帧修正后完整握手（InitCommandRequest/Ack → 事件通道 → GetDeviceInfo → OpenSession）

### 记录 #4：竞品 N-link 交叉验证 + 帧层补齐（2026-11-30，联调第 3 轮前）

- **来源**：GitHub `Wan-1230/N-link`（Kotlin/Android，连接层 `nikon-conn-kit`；据其 PROTOCOL.md，字段布局经"基准实现 v1.0.257（尼康官方 App 逆向）+ libgphoto2 + 真机全天日志"三方互证）。本记录仅摘录协议事实用于互证，不复制其代码。
- **记录 #3 的 u32 帧格式修复被完全背书**：包头 8B 小端 `length u32 + type u32`，类型表 1–14 与本项目修正后一致（Probe 13/14、Event 8、Cancel 11、InitFail 5）
- **本次补齐（记录 #3 未覆盖的 3 处载荷错误）**：
  1. OperationRequest 缺 **dataPhaseInfo u32@0**（1=无数据/data-in，2=data-out；恒 1 会让 data-out 失效）→ 已补，当前操作固定 1
  2. InitCommandAck 布局 = connId u32@0 + **相机 GUID 16B@4** + UTF-16LE 相机名@20（旧解码漏跳 16B GUID，相机名会解析成乱码；connId 本就正确）→ 已补 `skip(16)`
  3. Cancel 载荷 = 仅 transId u32（12B 总长），旧 18B 写法（reason u16 + 保留 u32）已改
- **握手时序（竞品真机全天统计，2026-10-14）**：
  - InitCommandAck → 事件通道建链需**稳定等待 ≥650ms**（成功全部发生在 settle≥650ms 轮次；0ms 立即建链从未成功，事件通道建链后 6~12ms 即被相机复位）→ establish 已加 650ms 等待
  - **InitEventAck 后立即在事件通道发 PING(13)**：缺少这一步相机 ~4s 后断开并严拒后续连接（PONG 不强制，发出即满足相机预期）→ PtpSession 新增 `sendEventKeepalive()`，establish 在事件通道建立后立即调用
  - 空闲保活：命令通道每 20s PING（竞品基准实现同款）→ CameraConnection 新增 20s 定时器（事务进行中跳过，PONG 静默处理）
- **OpenSession 容错**：0x201E SessionAlreadyOpen 视为已打开继续（相机残留会话场景，竞品同款）→ CameraClient.openSession 已容错
- **两处存疑保留（未改）**：
  - Event 载荷是否含 transactionId：竞品解析 `code u16 + params`（无 txid），libgphoto2 读 `code u16 + txid u32 + params`；本项目按 libgphoto2 保留 txid 读法，若真机事件参数错位（如 ObjectAdded 句柄异常）再改
  - OpenSession 顺序：竞品先 OpenSession（随机会话号）再 GetDeviceInfo；本项目按标准 GetDeviceInfo → OpenSession(1)（txid=0），libgphoto2 同序可用
- 竞品参考要点（后续阶段）：mDNS `_ptp._tcp`（CIPA DC-X005，UDP 5353）发现；主机配对 0x952B/0x935A（STA 模式相关）；分段读 0x101B 失败切 0x9431；AP 模式相机其测试机型固定 192.168.1.1（Z50II 实测 192.168.50.1，以实机为准）
- 待验证：本记录全部修正后的完整握手链（InitCommandRequest 50B hex → InitCommandAck（相机名应正确）→ 650ms → 事件通道 → 事件 PING → GetDeviceInfo → OpenSession → Ready）

### 记录 #5：真机连接成功 + 遥控三症状根因（2026-11-30 凌晨，联调第 4 轮）

- **连接链全通（记录 #4 修正后首次真机验证）**：`连接至PC(Wi-Fi)` 模式，相机 AP 固定 `192.168.1.1`（手机 192.168.1.2/24；竞品文档同款"AP 模式相机固定 192.168.1.1"——**23:11 之谜告破：当时 192.168.1.1 就是相机本体**，accept-then-close 是对 u16 畸形帧的正确拒绝）。日志时间线（00:40:06）：TCP 15740 → InitCommandRequest(50B) → **22ms** 握手成功 `Z50_2_8157741`（连接号 1，相机名经 GUID skip(16) 修复后正确解析）→ **685ms** 后事件通道建立 → 事件通道 PING → 相机回 PONG → GetDeviceInfo `Nikon Corporation Z50_2 VV1.11` → OpenSession → Ready（全程 <1s）。此后事件通道持续收到 DevicePropChanged（拨盘变动触发多路 refreshStatus），记录 #4 的"Event txid 存疑"中 libgphoto2 读法未再保留（见下）。
- **症状一"进入遥控页提示实时取景未开启"根因（双重）**：
  1. 尼康取景操作码此前整体 **-1 错位**：本项目 START=0x9200/END=0x9201/GET=0x9202/MF=0x9203/CAF=0x9204，而竞品双源（app 层 + 连接库）与 libgphoto2 一致为 **0x9201 StartLiveView / 0x9202 EndLiveView / 0x9203 GetLiveViewImage / 0x9204 MfDrive / 0x9205 ChangeAfArea / 0x9200 GetPreviewImg**。与记录 #1 USB 实测互证：Z50II 广播 0x9201–0x9205（即 Start/End/Get/Mf/CAF）、**不广播 0x9200（GetPreviewImg）**——错位映射恰好把"未广播的 0x9200"当成了 StartLiveView。→ NikonVendor 五码已修正
  2. 遥控页 `tryStartLiveView` 用 `hasOp(START_LIVE_VIEW)` 门控 → 0x9200 未广播 → **静默 return，取景从未发起**（日志实证：进页只有 4×GetDevicePropDesc，无任何取景操作）。→ 已移除门控（尼康惯例不广播取景码，digiCamControl 同策略，响应码判定）
- **症状二"拍摄没有反应"关联修复**：尼康 SDRAM 拍摄后上报**私有事件 0xC101 ObjectAddedInSDRAM / 0xC102 CaptureCompleteRecInSdram**（param1=新句柄；`0xFFFF0001`=无句柄哨兵），标准 0x4002/0x400D 延迟或不来（竞品真机互证）→ 遥控页事件分发已接入（拍后回显/完成提示）。另 startLiveView 增加 DeviceBusy 重试（真机开取景常先回 0x2019，3 次×300ms，竞品"重发+静默期"同款）。拍摄链本身待本轮日志确认（Wi-Fi 模式是否广播 0x90C0 未知，已加日志）。
- **症状三"快门/ISO 不自动更新"**：页面已在 DEVICE_PROP_CHANGED 时重查（@ObservedV2/@Trace 链路完整），且日志证实拨盘变动有事件流入——待本轮带事件日志复测确认剩余环节。
- **EVENT 载荷 txid 裁决**：记录 #4 两处存疑之一落定——竞品真机全天日志验证的 `parseEvent` 为 **`code u16 + params`（无 txid）**，本项目按规范读 `code u16 + txid u32 + params` 会使 params 整体错位 4 字节（ObjectAdded 句柄被吃进 txid、`params.length===0` → 回显永不触发）。→ PacketCodec EVENT 解码已去除 txid；保留原始帧 hex 日志供真机核验
- **新增诊断日志**：EVENT 帧原始 hex + 语义事件行（code/参数个数/参数 hex）、非 OK 响应码（`OP 0x… 响应 0x…`）、连接后 Wi-Fi 模式广播操作码全表（`支持操作码(n): 0x…`）；`STORE_FULL` 常量修正 0x4013→0x400A
- **hilog 抓取方法沉淀**：设备端 grep 会因中文乱码触发 toybox 二进制抑制（恒 0 行），必须 `hdc shell "hilog -x"` 全量落地 PC 后按 UTF-8 解码过滤 `lens_bridge`；hilog 缓冲 ~9016 行，系统日志 1-2 分钟即可冲掉目标段，**复现后要立即抓取**
- 待验证：修正后取景流（StartLiveView 0x9201 → GetLiveViewImage 0x9203 → 帧 JPEG 解码）、拍摄链（0x90C0 广播与否 + 0xC101/0xC102 事件流）、拨盘属性自动刷新

### 记录 #6：遥控实测反馈修正（2026-11-30，联调第 5 轮）

- **真机反馈（记录 #5 修正版部署后）**：
  - ✅ **相机侧按快门 → 手机正常回显一张图**：事件通道 + EVENT 无 txid 新解析 + ObjectAdded/0xC101 句柄 + GetObjectInfo + GetThumb 全链路打通
  - ✅ 光圈显示正常；❌ 快门显示固定 1/33333；❌ ISO 固定 100 不变；EV 未测
  - ❌ 手机端按快门：相机不执行拍摄（界面无失败提示）
- **快门显示根因（格式化 10 倍 bug）**：记录 #1 已实证 ExposureTime 单位 0.1ms（333=1/30s），`formatPropValue` 误用 `100000/value`（应 `10000/value`），1/30s 显示成 1/300、value=3 显示成 1/33333。**value=3 本身疑为真实自动曝光值**（3×0.1ms=1/3333s≈1/3200s 实存快门速度；亮环境下 ISO 100 + 1/3200 + 光圈正常 三值自洽，"假值"观感来自 10 倍显示 bug 与自动曝光的巧合）。→ 公式已修；下轮日志（新增 PropDesc 头部 64B hex）可终验
- **手机端拍摄无反应根因（响应码未校验）**：`captureInSdram`/`capture` 直接返回 `execute` 结果**不检查 responseCode**——相机拒绝（疑 0xA00B NotLiveView：LV 未实际开启时 0x90C0 被拒，或 Wi-Fi 模式未广播 0x90C0 走了 0x100E 被拒）时 promise 照常 resolve，页面提示"已拍摄"，相机实际未释放快门。→ 三个拍摄方法全部补 `checkOk`
- **拍摄链重构（竞品对齐）**：`conn.capture()` 改三级阶梯 **0x9207 InitiateCaptureRecInMedia（写卡，取景/非取景态均可用，竞品主快门入口）→ 0x90C0 SDRAM（LV 态）→ 0x100E 标准**，各级非 OK 落下一级，全败抛聚合错误；新增 `NIKON_INVALID_STATUS=0xA004`（状态不允许：查模式拨盘/回放菜单）与 `NIKON_NOT_LIVE_VIEW=0xA00B`（未处于实时取景）响应码中文释义（竞品登记同款）
- **诊断增强**：`getPropDesc` 打印响应头 64B hex（default/current 槽位核验，枚举表不打防刷屏）
- **待下轮真机验证**：取景流是否真正跑通（上轮反馈未提及画面状态，日志见 0x9201/0x9203 序列）、手机端拍摄（0x9207 阶梯 + 响应码）、快门/ISO 真实性与刷新
- **hilog 保留提醒**：手机拔线后 hilog 缓冲仍在机身内存，熄屏状态系统日志极少，测试段日志大概率保留；手机下次连 USB 第一时间全量抓取

### 记录 #7：模拟器 + mock 回归环境与断线恢复修复（2026-11-30，无相机联调）

- **回归环境**（真机不在场时的完整替代）：DevEco 模拟器（Mate 90 Pro，API 26）+ 竞品 `mock_nikon_ptp.py`（PC :15740）。模拟器 QEMU NAT 内宿主机地址为 **10.0.2.2**；`wifiManager.getIpInfo()` 在模拟器返回空，自动候选只剩固定 192.168.125.1 → 需手动地址入口
- **新增设置页「连接」卡片**：调试用相机地址（`host[:port]`，AppSettings 持久化 `debug_camera_addr`），`connect()` 无显式目标时优先尝试该地址再落自动候选；`CameraConnection.parseAddress` 静态校验（IPv4 四段 0-255 + 可选端口 1-65535，非法忽略）。支撑模拟器联调与相机加入局域网（非网关地址）两类场景
- **mock 修正**：原 25B `FAKE_JPEG` 仅 SOI/APP0/EOI 头、无图像数据，ImageSource 解码必失败（取景页停在"正在取景…"）；wrapper（`mock_v2.py`）替换为 System.Drawing 生成的 64×64 真 JPEG 后取景全链路渲染通过
- **修复：意外断线旧取景引擎泄漏**——`LiveViewEngine.running` 恒真、定时器空转（帧失败日志刷屏且永不自停）；`onSessionClosed` 现先停旧引擎再重连
- **修复：断线重连后取景不恢复**（重连回到 Ready 后遥控页卡"实时取景未开启"且无重启入口）——新增 `resumeLiveViewAfterReconnect` 标志（断线时记录是否处于取景，重连成功自动恢复）；实测断线到取景恢复 **3.2s**，Ready→LiveViewActive 仅 **17ms**；遥控页"实时取景未开启"占位区改为**点按重试**
- **回归结论**（全部通过）：手动地址连接、握手链（INIT→事件通道→PING→GetDeviceInfo→OpenSession）、`支持操作码(24)` 日志、取景全链路（0x9201→0x9203→JPEG 解码→Image 渲染）、拍摄阶梯（0x9207/0x90C0 未广播正确跳过→0x100E 参数 [0,0]）、AF（0x90C1）、意外断线→自动重连→取景自动恢复
- **日志质量**：`取景帧失败: undefined`（解码 API 抛非 Error 对象，`e.message` 为 undefined）→ LiveViewEngine 改用 `Logger.errText` 兜底
- **mock 已知局限**（区别于 app 缺陷）：0x1014/0x90C0/0x9207 未实现（props 面板显示 `--` 属预期、拍摄走 0x100E 兜底）；设备名缺 PTP 字符串长度前缀，app 显示截断为 NIKON-LINK-MOC（真机 Z50_2_8157741 正常）；不发任何事件（回显链路无法在 mock 验证）

### 记录 #8：取景延迟/帧稳定优化 + 60/120fps 可行性评估结论（2026-11-30）

- **60/120fps 评估结论（决策：不做）**：尼康取景 0x9203 为请求-响应 JPEG 模型，无推流操作码；相机侧 LV 编码器生成率封顶 ~24-30fps（社区工具 USB 实测），EVF 的 60/120Hz 刷新为内部显示总线、不经 PTP 暴露。三条传输路径全部被相机侧封顶：WiFi AP（2.4GHz n 带宽 24fps×100KB≈19.2Mbps 已近实用上限）、WiFi STA（同射频瓶颈 + 多一跳空口，≤AP）、USB 2.0（带宽充裕仅占 ~13%，价值在低延迟低抖动而非帧率）。**优化目标定为延迟与帧稳定，60/120 放弃**；USB 传输层未立项，留作备选。
- **TCPNoDelay（WifiTransport）**：轮询式请求-响应协议对 Nagle+延迟 ACK 交互引入的 40-200ms 尖刺极其敏感——本项目此前未设置。现为命令/事件双通道在 connect 成功后 `setExtraOptions({ TCPNoDelay: true })`（字段名核实自 SDK `@ohos.net.socket.d.ts` L1849，注意大小写 `TCPNoDelay`），失败仅降级不阻断连接。
- **LiveViewEngine 流水线化**：旧版"解码完成才允许拉下一帧"改为"帧字节一到立即放行下一帧拉取，解码异步并行"，解码时间从每帧周期中移除。配套三个守卫：
  - **帧序号守卫**（`seq <= shownSeq` 丢弃）：解码乱序完成时旧帧不回跳画面
  - **generation 守卫**：stop/start 循环（断线重连自动恢复）间，旧会话迟到帧不污染新会话
  - **在途解码上限 2**（`MAX_DECODING`）：解码慢于拉流时丢帧字节保内存有界（约 3MB/帧）
- **实测帧率打点**：每 5s 输出"实测上屏帧率: X.X fps（档位 N）"，作为真机联调时量化优化效果、调档位的度量工具。
- **模拟器+mock 回归（全绿）**：双通道 `TCPNoDelay 已启用` 日志确认；15 档实测 **12.7-13.0fps、波动 ±0.1**（模拟器定时器精度下限）；拍摄 0x100E / AF 0x90C1 正常；断线→重连→取景自动恢复 **Ready→LiveViewActive 仅 3ms**（优化前 17ms，noDelay 亦作用于 0x9201 请求下发）；断线窗口 **0 条帧失败日志**（旧引擎停止 + 新引擎 generation 隔离生效）。
- **真机预期**：mock RTT 极小，流水线/noDelay 的主要收益（消除 Nagle 尖刺、隐藏真机 30-50ms RTT 下的解码时间）需真机验证——下次联调用打点日志对比优化前后 fps 与波动。

### 记录 #9：取景画面比例自动适应（2026-11-30，模拟器 + mock_v3 轮换回归）

- **需求与方案**：遥控拍摄画面随相机选择的比例（3:2 照片 / 16:9 视频等）自动适应。结论：**显示侧天然自适应**——`RemoteControlPage` 取景 Image 一直用 `ImageFit.Contain`，JPEG 自带像素尺寸即唯一事实源，无需轮询任何 prop；补充的是**可观测性**：`LiveViewEngine` 新增 `logFrameSize`（`PixelMap.getImageInfo()`，尺寸变化时打日志，API 核实自 SDK `@ohos.multimedia.image.d.ts` L4927）+ 静态 `aspectLabel`（已知比例 1% 容差匹配：1:1/5:4/4:3/3:2/16:9/16:10/21:9，未命中输出两位小数）。
- **回归环境 mock_v3**：三比例轮换——`importlib` 加载原 mock，后台线程每 8s 替换 `mod.FAKE_JPEG`（1:1 绿 64×64 / 3:2 红 96×64 / 16:9 蓝 128×72，System.Drawing 生成）；app 断线自动重连后 LV 随之轮换。
- **回归证据（双侧闭环）**：
  - 日志侧：`取景帧尺寸: 64×64（比例 1:1）→ 96×64（比例 3:2）→ 128×72（比例 16:9）` 每 8s 正确轮换，连续多周期无解码失败；
  - 渲染侧（像素扫描，确定性验证）：LV 区域 1280×1849 内扫描中心列，红 3:2 色带高 **854px**（理论 853.3，顶 y990 vs 理论 991）、蓝 16:9 色带高 **720px**（理论 720，顶 y1057 vs 理论 1057.5），与 Contain letterbox 几何完全吻合，中点色与生成色一致。
- **坑：base64 手工复制损坏（v3.1）**：长重复 base64 串复制时多带 20 字符（重复段多抄一份），三个 JPEG 全坏 → 设备端每帧 `Decode failed. e.g.,Decode image header failed.`（首帧起连续）。诊断关键是**对照实验**：换回已验证的 mock_v2 失败立即消失 → 锁定 mock 侧而非 app 构建；再 diff 两文件 blob（948 vs 968 字符，位 214 起分叉）实锤。**v3.2 教训：JPEG 落盘为文件、mock 启动读文件，杜绝任何长字符串手工转录**；PowerShell GDI+ 校验 JPEG 不可靠（对已验证可解码 blob 也报"参数无效"），以设备端解码为最终判据。
- **坑：`hdc install -r` 不保证重启运行中 app**：本次旧进程持续打日志、`aa force-stop` 后又出现未解释 PID，且 `aa start` 对运行中 app 只前台化不重启。**干净部署规程**：`force-stop` → `pidof` 验证为空 → `install -r`（看全量输出 "install bundle successfully"，勿截尾）→ `aa start` → `pidof` 确认新 PID；脚本点击前必须核对当前页面（误触取景画面触发过 AF）。
- **真机待办**：Z50II 切拍摄比例/模式（照片 3:2、视频 16:9）时观察 `取景帧尺寸` 日志即可确认 0x9203 实际送出尺寸及是否随模式切换。

### 记录 #10：悬浮页签栏落地 + NavBarContent 112vp 收缩根因 + 全屏安全区回归（2026-11-30，模拟器 + mock_v3.2 回归矩阵）

- **目标形态**：底部悬浮胶囊页签栏（三页签：拍摄|连接向导 / 影库 / 设置，随连接状态切 tab0 文案），内容全高。落地配方：`Tabs.barOverlap(true)` + `.barFloatingStyle({ backgroundBlurStyle: BlurStyle.Thin, backgroundBlurStyleColor: '#F0F5FA', backgroundEdgeLight: '#33FFFFFF' })`，页签图标 `TabBarSymbol`。
- **坑：`TabBarSymbol` 必须用对象字面量而非 `new`**：dumpLayout 树里它是 `declare class`（.d.ts 环境声明，无运行时构造器），`new TabBarSymbol(...)` 打包不报错但运行时首帧 jscrash（faultlog `20261130141321`，栈内 `new SymbolGlyphModifier`）。字面量 `{ fontWeight: ..., fontColor: ... }` 正确。**环境声明类一律不 new**。
- **坑：`barFloatingStyle` 硬前置 `barOverlap(true)`**：不设 overlap 时悬浮样式静默不生效（页签栏仍占常规布局位）。SDK `tabs.d.ts` L509 三条件（API18+、Stack 模式页签、barOverlap）需同时满足；遗漏 overlap 时无任何编译期/运行期报错，只能靠 dumpLayout 里 TabBar 几何位置判断。
- **根因：NavBar 112vp 隐性预留（本次最难的一关）**：配方全对后 TabBar 渲染了，但 NavBarContent 高度=屏高−112vp，底部 112vp（≈胶囊高+边距）纯白、胶囊整体上移。dumpLayout 定位：Navigation 的 NavBar 在 Free 模式下即使页面没写标题栏/工具栏，也**默认预留 56vp 标题栏 + 56vp 工具栏的空布局**（`systemBar` 避让之外的第二层收缩）。修复：Navigation 链式 `.hideTitleBar(true)` + `.hideToolBar(true)`（`navigation.d.ts` L2349/L2501，属性名与 `NavDestination` 同名方法区分清楚）。修复后 NavBarContent 全高。
- **回归：`setWindowLayoutFullScreen(true)` 顶入状态栏（错误配方，已移除）**：排查 112vp 时曾引入全屏（FAQ faqs-arkui-263 指其解决手势区 98px 遮挡），它让窗口延伸进状态栏 → 推入子页 TitleBar origBounds `[0,0][1280,196]`（标题 y57-139 **藏进状态栏**）、拍摄页参数条 `[0,0][1280,161]` 同样顶入；用户实测发现"顶部安全区失效"。**结论：全屏是错误配料，真正的修复是 hideTitleBar/hideToolBar**；已从 `EntryAbility` 删除该调用，安全区随窗口默认避让恢复（子页标题 `[224,193][504,275]`、参数芯片 y164 起，均低于状态栏下沿 137px，像素扫描 y104-172 干净）。悬浮胶囊与手势区的关系由 `barFloatingStyle` 自身的 28vp 沉底边距保证，无需全屏。
- **回归矩阵（模拟器 + mock_v3.2，计划见 `.deveco/plans/1795930334702-clever-planet.md`）**：可执行 7 项全过——冷启动向导+胶囊三页签；连接（握手 NIKON-LINK-MOCK→tab0 自动变"拍摄"→LV 开流 12.7-14.7fps、比例 1:1/3:2/16:9 轮换）；切影库帧日志即停、切回 0.3s 恢复；设置页 4 子页（相机信息含电量 `--` 为 mock 局限/相机地址/帧率档位选中态/关于）全部推入验证；**调试日志 Toggle** 关→12s 无帧日志、开→立即恢复（Logger 全级别门控生效）；跳过 RAW Toggle 经 dumpLayout `checkable/checked` 属性验证翻转+回位；断开→未连接+tab0 回落"连接向导"；全程无新增 faultlog。**横屏 3 项（2/5/7）模拟器不支持旋转，留真机**（横屏拍摄页全屏沉浸设计保留，届时需评估取景区 `expandSafeArea`）。
- **UI 验证方法论（verify_ui 不可用后）**：agent 内置 UI 工具对真实布局的匹配度不足（报告与 dumpLayout/像素证据矛盾），本矩阵全部改手工 `hdc` 验证——`uitest dumpLayout` 组件树（**语义：`origBounds`=真实布局矩形，`bounds`=被状态栏等避让区裁剪后的可见矩形**，如全屏期 BackButton origBounds `[56,28]` vs bounds `[56,137]`）+ 自写 PowerShell 像素扫描（按行统计非白像素与 xRange，定位内容起始行/色带高度）+ `uinput -T -c x y` 点击 / `-K -d 2 -u 2` 返回。**坑：`.ps1` 必须 ASCII-only**（UTF-8 中文注释被 PS5.1 按 GBK 误读导致脚本语法损坏）；hilog 设备侧 `hdc shell "hilog -x | grep -aE '…'"` 比 PC 落盘再过滤可靠（PC 侧 `hdc shell >` 输出为 UTF-16LE）。
- **关键几何（竖屏 1280×2832、vpr 3.5 供复测）**：状态栏 0-136px；修复后胶囊 `[206,2440][1074,2636]`（内容底 2734−28vp 边距）；tab 点击中心 y≈2538，tab0/1/2 中心 x≈351/640/929；可滚动内容底部预留 `FLOATING_BAR_CLEARANCE`=96vp（实际需要 ~84vp，留有余量）。

### 记录 #11：`@Builder` 多参数传参不刷新（取景帧率档位值陈旧 bug）+ 页签自主切换异常插桩（2026-11-30，模拟器 + mock_v3.2）

- **现象**：设置→取景帧率子页选择 24fps 返回设置页，行值仍显示旧档位（如"标准 15fps"）。
- **根因：`@Builder` 多参数按值捕获**（skill 规则表 16）：`menuRow(title, subtitle, value, onTap)` 4 参数形式在**首次渲染时把 `value` 拷贝为形参**，此后 `conn.prefFps @Trace` 变化只会触发组件重建，但重建时传入的仍是组件树持有的旧拷贝来源——多参数 @Builder 不建立响应式依赖，`fpsLabel(this.conn.prefFps)` 的叶子直读写在**调用方求值处**（@Builder 体内，参数已固化），故不刷新。对照实证：`connCard` 直接在 @Builder 体内叶子直读 `@Trace` 字段（回归 #9 验证过"未连接"正常出现）→ 直读模式响应式成立，问题锁定在参数传递形式。
- **修复两处（不同模式，按场景选择）**：
  - `SettingsPage.ets` 取景帧率行：拆出**专用 `fpsMenuRow()` @Builder**，体内直读 `fpsLabel(this.conn.prefFps)`（叶子直读模式，与本 app 已验证的 connCard 一致，用户报告路径用最保险方案）；
  - `CameraInfoPage.ets` `infoRow`：改**按引用单对象传递**——`interface InfoRowSpec { label: string; value: string }` + 形参 `$$: InfoRowSpec` + 调用处对象字面量（规则 16 合规形态；CameraInfoModel 全 `@Trace` 字段、keepalive `refreshTask` 会回写 battery/storage，页面存活时必须响应式）。**接口类型必须显式声明**（`$$: { label: string }` 匿名类型报 10605040）。
- **验证闭环（模拟器 + mock_v3.2）**：前向 24→15 ✓（行值"标准 15fps"+ hilog `实测上屏帧率: 14.8 fps（档位 15）`）；反向 15→24 ✓（行值"流畅 24fps"+ 实测 `21.4 fps（档位 24）`，mock 生成上限）；冷启动持久化档位正确恢复（`loadRuntimePrefs`）。全库 @Builder 审计：`stepItem`/`textCard` 参数静态无碍；`paramsItems` 为 ForEach 数据驱动无碍。
- **插桩（为排查页签自主切换异常）**：上一测试会话观察到 app 在无输入时自主切回 tab0（状态 4↔5 振荡 9 次、间隔 0.5-12s，之后 60-90s 周期复发），干扰反向验证。已加 5 处 `Logger.debug`：`Index.onTabChanged`（页签切换含前后 index+状态）、`ShootTab` 挂载/卸载（区分条件分支重挂载）、`@Monitor('isTabActive')` 进入（区分 @Monitor 与 aboutToAppear 触发）、`tryStartLiveView`/`safeStopLiveView` 调用点（0x9201/0x9202 归因）。**干净会话复测：设置页空闲 ~7 分钟 + fps 子页 push/pop + 完整页签切换序列，零翻转、日志流与预期代码路径逐行吻合**——异常未复现（旧会话特殊条件：长时间运行+多轮部署连接+密集注入），插桩保留，复现时可从日志直接定位触发源。
- **hilog 采集坑补充**：设备缓冲会被 LV 运行期 0x9203 调试洪流（~15 行/s）数分钟轮转掉，窗口转瞬即逝；LV 停止后缓冲可保留全部窗口。PC 侧流式落盘（`Start-Job` + `hdc shell "hilog -x" | Out-File`）可行但作业可能提前断流（本次 ~74s），**复现实验优先在 LV 停止状态下进行**（设置页空闲），设备侧窄 grep 兜底。


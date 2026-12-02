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
| `0x5005` | WhiteBalance | 白平衡（标准段 + 尼康私有段 `0x8010`–`0x8018`，文案对齐机内菜单，记录 #20） |
| `0x5007` | FNumber | 光圈（只读展示） |
| `0x5008` | FocalLength | 焦段芯片（**单位 0.01mm**，真机实测 1600 → 16.0mm，记录 #20 回填） |
| `0x500A` | FocusMode | 对焦模式（尼康私有枚举 `0x8010`/`0x8011`/`0x8012` → AF-S/AF-C/AF-A，记录 #20） |
| `0x500D` | ExposureTime | 快门时间（只读展示；raw 为真实曝光时长，前端 `ShutterTable` 吸附标称 1/3 档，记录 #20） |
| `0x500E` | ExposureProgramMode | 曝光模式 |
| `0x500F` | ExposureIndex | ISO（只读展示；Auto ISO 时仅报基础值，实际拍摄可能更高，记录 #20） |

EV 等尼康私有属性：连接时已打印 DevicePropsSupported dump（记录 #20），真机 Wi-Fi 支持面标定待联调回填。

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

拍摄策略（记录 #20 修订）：LV 感知三级阶梯——实时取景中 `0x90C0`（SDRAM，最快）→ `0x9207` → `0x100E`；非取景态 `0x9207`（写卡，补参 `[1,0]`）→ `0x90C0` → `0x100E`。各级 hasOp 门控 + 响应非 OK/异常落下一级并记日志，全部失败抛聚合错误；`0x9207`/`0x90C0` 响应 0xA001 DeviceBusy 自动重试（3 次 × 300ms）。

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

### 记录 #12：侧边收起页签栏 + 拍摄页布局重排与相机状态行（2026-11-30，spec sidebar-tabs-camera-status 实现轮）

- **自绘 TabBarFloat 方案与决策依据**：`Tabs.barHeight(0)` 永久隐藏系统页签栏，`Index` 改 `Stack{ Tabs; TabBarFloat }` 自绘悬浮层。否决备选依据——系统悬浮栏（`barFloatingStyle`）：智感握持 `adaptToHandedness` 不支持的设备无回落路径，且无法实现"收起为侧边把手"形态；系统迷你栏（压缩 barHeight）：仍是系统栏渲染，无法贴缘半露、无法拖动收起。底部胶囊复现记录 #10 实测几何（248×56vp、底边距 28vp、三页签选中绿 #2E7D32/未选 #999999），把手 22×88vp 贴缘胶囊（`SymbolGlyph` chevron_down，`HitTestMode.Transparent` 保证把手/胶囊外点按穿透到取景画面对焦）。
- **收起/展开状态机**：`@Monitor(currentIndex/isOnline)` 联动——`currentIndex===0 && isOnline`（值变化进入）→ SIDE；否则立即 BOTTOM（切页恢复/向导态不收起/断连恢复）。转场用 `TransitionEffect.OPACITY.animation({duration:300, curve:EaseOut})` 自驱动（SC-001 ≤1s / SC-002 ≤0.5s 达标，无需 animateTo 包裹）；拖动回弹 `getUIContext().animateTo`（200ms）。手动展开后停留拍摄页保持展开（@Monitor 仅值变化触发，同页停留无重入）；切页签经 `TabsController.changeIndex` → 既有 `Tabs.onChange` 停流链路保留（记录 #11 插桩不动）。
- **拖动收起（US4）**：展开态 `PanGesture(All)` 跟手（`translate(barDragX/Y)`），松手阈值 `max(rootWidth/2−148, 60)` 朝左/右收起吸附，未达回弹；把手 `PanGesture(Vertical)` 沿缘拖动 clamp（顶 72vp ~ 宿主高−168−88vp），旋转/尺寸变化经 `onAreaChange` + `@Monitor(isLandscape)` 双路重 clamp。
- **motion 握持订阅与 801/201 降级链（US6）**：`motion.on('holdingHandChanged')`（`@kit.MultimodalAwarenessKit`，API 20+）LEFT/RIGHT_HAND_HELD→把手换侧，NOT_HELD/BOTH_HANDS_HELD/UNKNOWN_STATUS→保持；`canIUse('SystemCapability.MultimodalAwareness.Motion')` 预检 + try/catch 801（能力缺失）/201（权限拒绝）降级默认右侧记日志；module.json5 声明 `ohos.permission.DETECT_GESTURE`（reason+usedScene，官方智感握姿示例同款声明）。**官方指导与示例均只做"声明+降级"，不含运行时授权申请流程**——若真机订阅恒 201，需评估补 `requestPermissionsFromUser`（遗留项）。
- **mock 0x1014/轮换/0x4006 事件扩展（mock_v3 v3.3，T004/T005）**：GetDevicePropDesc 应答表——电量 0x5001 U8 Range 0-100、对焦 0x500A STR 枚举 ['AF-C','AF-S','MF']、白平衡 0x5005 STR 枚举 ['Auto','Daylight','Cloudy','Incandescent']、曝光四项（0x5007/0x500D/0x500F/0x5010）既有语义补齐。STR desc 布局：`u16 propCode + u16 0xFFFF + u8 getSet + 单个 PTP-STR + u8 formFlag(0x00)`（app 端读单串后立即返回；Range 载荷不消费，`left>0` 预期：电量 3、EV 6）。属性轮换线程：对焦/白平衡 ~5s 轮换、电量 ~15s 步进，每次变化经事件通道推 DevicePropChanged(0x4006)（EVENT 帧 `u32 len + u32 0x08 + u16 code + u32 param`，无 txid，记录 #5 裁决同款）。self_test 对拍全 PASS（7 属性 desc + 1 事件帧 len=14）。
- **相机状态行（US3）**：`refreshCameraStatus()` 并行 `getProp(0x500A)/getProp(0x5005)/getBatteryLevel()` 写 `CameraInfoModel.focusModeText/whiteBalanceText/batteryPercent`，单属性失败单独 catch 置 '--'/−1（FR-012）；触发时机=页签激活 + DEVICE_PROP_CHANGED 与 `refreshProps()` 并行（FR-013，≤2s SC-007）；状态行三芯片（电量 Symbol 十档分档 battery_5..100percent + 对焦 + 白平衡）半透明深色底白字，竖屏位于取景与快门行之间、横屏浮层 margin 136vp（FR-015）。
- **拍摄页布局重排（US2）**：独立 AF 按钮删除（点画面对焦 0x90C1 保留），快门两分支 `justifyContent(Center)` 居中，controlsBar/controlsOverlay 底部安全区 padding 由 FLOATING_BAR_CLEARANCE(96vp) 收窄 40vp；横屏 toast 由 108vp 抬至 170vp（避开状态行），RemoteControlPage 不再引用 FLOATING_BAR_CLEARANCE（常量保留供向导/影库/设置——这些页面页签栏常驻展开，96vp 语义不变）。
- **真机遗留项清单更新**：①横屏旋转实机表现（模拟器不支持旋转，SC-008 代码审查通过，把手横屏 clamp 数值待实测校准）；②握姿真机换侧（801/201 降级路径模拟器已验，真机握持识别与 DETECT_GESTURE 授权待验）；③尼康 0x500A 对焦模式真机枚举文本（mock 为 'AF-C'/'AF-S'/'MF'，真机 STR 布局或双串待验，解析对拍已容错 left>0）；④电量 U8 数值直显 vs 真机 STR 型电量（真机 Z50II BatteryLevel 为 1-100 Range，记录 #1，与 mock 一致）。

### 记录 #13：真机直测三 Bug 修复——属性枚举映射/横屏声明/页签栏浅色化与快门避让（2026-12-01，模拟器 + mock_v3.4 回归）

- **背景**：真机（Z50II WiFi AP + Mate 80 Pro Max）人工测试发现三 Bug（用户直测，真机会话 hilog 已滚失、faultlog 无权限，根因靠屏显观察 + 参考材料定位）：Bug1 对焦芯片显示 32786（=0x8012）、白平衡芯片显示 2、相机 ISO AUTO 时显示 ISO 100；Bug2 解除旋转锁定手动横屏后拍摄界面不旋转；Bug3 页签栏近黑不可辨 + 展开态与快门垂直重叠 44vp 易误触。
- **Bug1 根因与修复**：FR-014"数值直显不翻译"设计在真机数值枚举下失效——真机 0x500A 返回 UINT16 枚举 desc current=0x8012（尼康私有值段 ≥0x8000，非 STR 非报错），0x5005 返回标准枚举 current=2（=Auto），0x500F 数值 100（Auto ISO 报基础值，与记录 #2 一致）。修复：`propTextOf` 改属性感知——WB 按 PTP 标准枚举 1-9 映射中文（1 手动/2 自动/3 单次自动/4 日光/5 荧光灯/6 白炽灯/7 闪光灯/8 阴天/9 阴影）、对焦标准 1-3（手动/自动/微距自动）+ 未知值 `hexOf` 十六进制兜底显示（0x8012 而非 32786，可读可上报）；ISO 保持数值直显（无已验证 Auto 检测途径，诚实优先）。新增 desc 诊断日志（`对焦模式 desc: current=0x… enum=[…]`，hexOf/hexList 文件级工具）——下次真机切换对焦模式读日志即可完成尼康枚举标定。
- **Bug2 根因与修复**：module.json5 EntryAbility 缺 `orientation` 声明（全项目无 setWindowOrientation，仅 mediaquery 监听）→ 补 `"orientation": "auto_rotation"`。模拟器 `devecocli emulator rotate right/left --target` 双向验证：横屏分支完整渲染（参数条浮顶 y=28、芯片浮层 margin 136、快门居中 x=2832/2、把手 clamp 至缘内 109.7vp）、回转竖屏布局复原。记录 #12 遗留项①关闭（模拟器实测替代"不支持旋转"旧结论——devecocli rotate 可驱动）。
- **Bug3 根因与修复**：TabBarFloat 栏背景 `#E61C1C1E`（90% 近黑）在黑色取景底上不可辨 → 浅色磨砂 `#CCF5F5F5` + `backgroundBlurStyle(BlurStyle.COMPONENT_THICK)`（复刻旧系统 FloatingTabBarStyle uiMaterial 浅色观感），未选中色 #999999→#808080、把手 glyph #FFF→#333 同步。误触修复：展开态栏 y∈[H−84,H−28] 与快门 y∈[H−116,H−40] 垂直重叠 44vp 且均水平居中 → TabBarFloat 新增 `@Event onVisualChange`（BOTTOM/SIDE 切换时上报）→ Index `@Local barExpanded` → ShootTab `@Param barExpanded`，展开时快门行底 padding 40→92（抬升 52vp，留 8vp 间隙），横屏 controlsOverlay 同步、statusRowOverlay margin 136→188、toast 170→222，`.animation(220ms EaseOut)` 过渡；toast margin 改 builder 体内计算（按值传参不刷新，记录 #11 同款约束）。
- **mock_v3 v3.4**：复现真机 Bug1 场景——对焦 0x500A STR→UINT16 枚举 `[0x8012,0x8010,0x8011]`（初始 0x8012 与真机一致）、白平衡 0x5005 STR→UINT16 标准枚举 `[2,4,5,6]`（初始 2=自动），self_test 对拍更新（enumCount 3/4），`build_string_desc` 保留未用；其余（电量 Range 步进/曝光四项/轮换 0x4006 事件）不变。
- **回归结果（Mate 90 Pro 模拟器，API 26）**：芯片 `0x8012`/`日光`/`72%` 随 0x4006 事件轮换刷新（对焦 hex 兜底 ✓ WB 映射 ✓）；展开快门行实测抬升 182px=52vp@密度3.5（电量芯片 2220→2038）、页签标签回归 y=2567、视觉模型确认栏浅灰磨砂（≈#E0E0E0）选中绿/未选灰层级清晰；拖动收起把手吸附左缘 [7,1870]、快门行回落 40vp；旋转双向布局切换正常；hilog desc 诊断日志输出正常；faultlog 当日零新增。
- **环境备忘**：模拟器屏幕实际 1280×2832（底部约 32vp 系统导航避让区，内容区≈2720），横屏 2832×1280——几何对拍须按避让后内容区计算；mock_runner v2 改 `Start-Process` 直重定向 + 端口占用预清理（v1 读管道循环 + `-f` 格式串在子进程报 FormatError 且管道句柄继承导致调用挂起）。
- **遗留项（下次真机）**：①尼康 0x500A 枚举语义标定（0x8010/0x8011/0x8012 ↔ AF-S/AF-C/MF?——真机切对焦模式读 desc 日志即完成）；②ISO Auto 检测（0x500F desc 枚举 28 值或含 Auto 哨兵，读 enum 日志判定）；③浅色磨砂真机观感与 COMPONENT_THICK 性能确认；④Bug4：相机休眠唤醒后取景不自动恢复（待修，疑半开 socket 无错误需取景帧看门狗）。

### 记录 #14：仿华为相机重构回归——入口缩略图/返回恢复取景/拍照联动三链路修复 + 断连 jscrash（Bug 5）（2026-12-01，模拟器 + mock_v3.5/v3.6 回归）

- **背景**：Rev.4 重构（去 Tabs → Navigation 入口 + 焦段芯片 0x5008 + 单一 Column 横竖屏重排，plan `huawei-style-shoot-page-refactor`）后模拟器全量回归，暴露三处链路断裂与一处断连崩溃。
- **入口缩略图根因（修 mock 不修 app）**：app 按真机 Z50II 字节级捕获解析 ObjectInfo 的 **4 个** PTP-STR（文件名/拍摄日期/修改日期/keywords，§7 记录 #1），基础 mock `build_object_info` 只发 3 串 → 第 4 次 `readPtpString`→`readU8` 在 pos==total 时 `DataView.getUint8` 抛 RangeError → parseObjectInfo 失败 → GetObjectInfo 拒绝 → 入口缩略图任务静默失败。修复 mock 忠实真机：`build_object_info`/`build_dir_info` 补第 4 空串（146B/130B）；`ptp_str("")` 改单字节 `0x00`（原 `01 00 00` 三字节非真机空串形态）。StorageInfo 两串（描述+卷标）核对匹配。验证：`GetStorageIDs→GetObjectHandles→GetObjectInfo(0x10001)→GetThumb 0x100A` 链通，入口渲染缩略图非占位。
- **返回恢复取景（两段修复）**：①系统返回键 pop 无结果 → onPop 不触发（官方 FAQ faqs-arkui-905：onPop 仅在带结果 pop 时回调）→ Gallery/Settings NavDestination 补 `.onReady` 存 pathStack + `.onBackPressed` 自行 pop 并 return true；Gallery 返回优先关预览遮罩。②**`pop(true)` 命中 `pop(animated?: boolean)` 重载**而非 `pop(result: Object, animated?)`（SDK navigation.d.ts 双签名 L947/L986）→ 带结果 pop 的结果值必须非布尔 → 改 `pop(1)`（官方 FAQ faqs-arkui-12 同款模式）。验证：`Gallery onBackPressed → 影库页返回，恢复取景 → tryStartLiveView 调用 0x9201` 同毫秒三连（14:01:07.708/709），设置页同款（14:02:49.320），mock 端 0x9203 帧流恢复。
- **拍照联动（mock v3.6）**：基础 mock 0x100E 仅回 OK、从无 ObjectAdded 事件 → 回显浮层/影库 unshift/入口缩略图"拍完即见"链路从未走通。mock v3.6：0x100E 应答 OK 后 0.8s（写卡耗时仿真）经事件通道广播 `ObjectAdded 0x4002`（EVENT 帧 = u32 总长 + u32 类型 0x08 + u16 事件码 + u32 参数句柄，同 0x4006 布局），句柄 0x00010002 起递增；`GetObjectHandles 0x1007` 改动态句柄列表（初始 2 项 + 拍照追加）；两分支补齐 `CMD_REQ` 请求日志（拦截分支绕过基类打印）。全链路验证：`CMD_REQ op=0x100E(InitiateCapture) tx=754 → [mock_v3] event ObjectAdded handle=0x00010002 → 回显浮层 DSC_0001.JPG（y=2119）→ gallery.items.unshift → 影库共 3 项`。
- **Bug 5（断连 jscrash，两次复现）**：杀 mock 进程模拟 Wi-Fi 断连 → app 必崩（13:38:49/13:44:00 两份同栈 jscrash）。根因：`liveContent` **嵌套 if**——外层判 `conn.liveView !== undefined` 与内层读 `conn.liveView.currentFrame` 是两个独立更新单元，断连回调置 `liveView = undefined`（CameraConnection L488）落在两级读取之间 → 内层更新函数解引用 `undefined.currentFrame` TypeError（栈 RemoteControlPage.ets:245:30）。修复：@ComponentV2 页面新增 @Computed `liveFrame`/`liveViewActive`（局部变量判空后取值，单表达式原子读）+ `liveContent` 扁平 if/else-if 单条件链。**教训：@ObservedV2/@Trace 可空属性的嵌套读取必须与判空在同一表达式/同一条件链内，跨 if 层级读取即引入更新竞态**。验证：杀 mock → 进程存活（pid 不变 14965）→ ShootTab 干净卸载（状态 6）→ 向导降级自动重试 → 手动重连恢复取景 → faultlog 零新增。
- **横竖屏单一 Column 验证**：横屏窗口 2832×1280，Column [0,0][2832,1182] 自然重排——参数条四列均分全宽（各 708px）、取景 [0,161][2832,650] 铺满、芯片行/控制行居中（快门 Circle 266px=76vp）；回竖屏复原无残留。无横屏分支、无拉伸挤压。
- **回归矩阵（全过，Mate 90 Pro 模拟器 API 26）**：连接→取景（0x9201/0x9203 帧 + 芯片轮换）；入口缩略图（GetThumb 链 + 渲染）；影库导航（共 3 项动态句柄）；设置导航+返回；拍照联动全链路；断连存活+重连恢复；横竖屏双向旋转；faultlog 零新增 jscrash。
- **遗留项**：①0x5008 焦段单位真机标定（desc 诊断日志就绪）；②Bug 4 相机休眠唤醒取景不恢复（待修）；③本轮修复（含 Bug 5）真机复验。

### 记录 #15：拍摄页横屏专用三栏布局——用户修正 Rev.4"单一 Column 自然重排"决策（2026-12-01，模拟器 + mock_v3.6 回归）

- **背景**：用户报告横屏下单一 Column 自然重排观感"变形"（#14 横竖屏验证节仅确认无拉伸挤压，未审视布局合理性），给出横屏 ASCII 规格：左参数纵栏（光圈/快门/ISO/EV）| 中央取景器 | 右侧状态芯片纵栏（焦段/对焦/白平衡/电量）+ 右缘控制纵列（设置顶/快门中/影库底）；竖屏布局明确保持不变。
- **实现（仅 RemoteControlPage.ets，plan `landscape-dedicated-shoot-layout`）**：①`mediaquery` 方向监听驱动 `@Local isLandscape`，`build()` if/else 双分支——`portraitLayout()`（Rev.4 基准原样迁移）与 `landscapeLayout()`（Row 三栏）；②statusRow 内联 4 芯片抽为无参 @Builder（focalChip/focusChip/wbChip/batteryChip），竖屏状态行与横屏芯片纵栏复用；③`paramsRailItems()` 横屏左栏变体（无 layoutWeight、左对齐，项体与 paramsItems 刻意 8 行重复——遵守无参 @Builder 纪律）；④entryButton/gearButton 去自身 margin，竖屏 controlsBar 用 Column 容器承接边距（竖屏渲染逐像素不变）。
- **废弃 API 规避**：模块级 `mediaquery.matchMediaSync` 已废弃（check arkts 报警）→ 改 `aboutToAppear` 内 `this.getUIContext().getMediaQuery().matchMediaSync('(orientation: landscape)')`（监听器改可空成员 + 判空 off），warning 基线保持 19 条不变。
- **横屏芯片纵栏顶对齐修正**：首版芯片 Column 缺 `height('100%')` → 内容包高被 Row 默认垂直居中（首胶囊 y=351），与规格"焦段与光圈/设置同行"不符 → 补 height 后顶对齐 y=42。
- **几何实测（2832×1280px，内容高 1182，密度 3.5）**：左栏文本 x=56（16vp 边距）四块纵排 y=42→462；中央取景 Stack [336,0][2303,1182]；芯片纵栏 [2303,0][2524,1182] 四胶囊自 y=42 纵排（间距 35px=10vp）；控制列 [2524,0][2832,1182] SpaceBetween——齿轮 [2580,42][2734,196] 顶、快门外环 [2524,458][2790,724]（266px=76vp 正中）、影库 [2580,986][2734,1140] 底。
- **验证矩阵（全过）**：竖屏回归逐像素一致（参数 y=164/212、芯片 y=2203-2220、控制行 290/640/990@2461）；横屏快门 (2657,591) 拍摄链通（0x100E tx=1780 → ObjectAdded handle=0x00010003 → DSC_0001.JPG 回显 y=1099，芯片轮换持续）；双向旋转切换（右旋三栏生效、左旋竖屏基准恢复）；faultlog 零新增 jscrash（仍为 Bug 5 旧档）。
- **测试注记**：模拟器 `rotate left` 偶发首个命令 no-op（报成功但方向不变），重试即恢复——旋转验证时先 dump 根 bounds 确认实际方向再断言；横屏向导"开始连接"按钮被 Scroll 裁切（可见区 y∈[1118,1182]），点击需取可见部分 (1416,1150)。
- **遗留项**：①真机横屏左右边缘刘海/圆角避让未做（模拟器无 cutout，真机 TODO）；②#14 遗留项不变（0x5008 标定/Bug 4/真机复验）。

### 记录 #16：恒竖屏 + 传感器横屏窗内旋转——旋转容器三段尺寸教训（'100%' 铺满/内容区实测/沉浸式安全区）（2026-12-01，模拟器 + mock_v3.6 回归）

- **背景与方案（plan `portrait-lock-sensor-landscape`）**：#15 横屏三栏经 mediaquery 方向监听驱动（仅窗口真实旋转才触发）；用户改为**恒竖屏窗口 + 加速度传感器**——module.json5 `orientation: "portrait"` 锁竖屏，`sensor.onAccelerometer`（`@kit.SensorServiceKit`，ACCELEROMETER 为 normal 级 system_grant 无需运行时授权）检测设备横置，窗内 `rotate({ angle })` 旋转绘制横屏三栏。角度映射（轴朝上读 +g，阈值 5、防抖连续 2 次、平放不切换）：x>0 → 90（逆时针补偿）、x<0 → 270、|y| 主导 → 0；订阅绑 aboutToAppear/AboutToDisappear，try/catch（201 参数/401 服务未就绪/14500101 传感器异常）降级恒竖屏。
- **旋转容器三段尺寸教训（本轮核心，层层递进三修复）**：
  - **教训 1——旋转 Stack 必须 '100%'**：rotate 不改布局尺寸，Stack 默认包内容 → 旋转后 AABB 越界/错位。补 `.width('100%').height('100%')` 后其布局尺寸=内容区全幅。'100%' 解析实证：NavBarContent 自身 [0,0][1280,2832]（全窗），其**正常流子组件**落安全区内容 [0,136][1280,2734]（上状态栏 136px/下手势区 98px），旋转 Stack 取 '100%' 后实测 [0,136][1280,2734]。
  - **教训 2——旋转包裹层尺寸取内容区实测而非整窗**：首版用 `display.getDefaultDisplaySync()` 整窗 2832px 尺寸 → 旋转后内容溢出到安全区（快门顶 75px 压入状态栏 [0,136]、参数文字进入手势区 vy 2734-2795），用户报"横屏顶部/底部安全区失效"。修复：删 measureWindow/display import，旋转 Stack `.onAreaChange` 实测内容区存 `@Local contentWidth/contentHeight`（**Area.width/height 类型是 Length 非 number**，首版 number 字段赋值报 2 处编译错），包裹层 `.width(this.contentHeight).height(this.contentWidth)` → 旋转后 AABB 精确 [0,136][1280,2734]，两方向零侵入。
  - **教训 3——沉浸式安全区用独立背景层 + expandSafeArea**：用户要求"顶部/底部安全区沉浸式渲染（黑底延伸进状态栏/手势条），但内容不能被安全区盖住"。实测条带为窗口白底 #FFFFFF/#EBEBEB → build() 重构：外层 Stack 首子放共享背景层 `Column().width('100%').height('100%').backgroundColor('#000000').expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])`，原 if/else（旋转分支/竖屏分支）原样内嵌。**勿给内容容器加 expandSafeArea**——那会扩布局边界把子组件卷入安全区；独立空层只扩自身绘制。验证：dump 背景层 [0,0][1280,2832] 全窗、条带 #FFFFFF→#000000、内容仍 [0,136][1280,2734]。
- **模拟器 rotate 语义（实证）**：仅支持 left/right（`portrait` 参数报 invalid），**相对 ±90°**——竖屏+right→angle270、竖屏+left→angle90、左横置+right→竖屏、右横置+left→竖屏；偶发首命令 no-op（报成功方向不变，重试即恢复）；方向断言以 hilog angle 日志 + dump 根 bounds 双确认为准。
- **几何实测（竖屏窗口 1280×2832，密度 3.5，沉浸式构建）**：angle=270——背景层 [0,0][1280,2832]；旋转 Stack=包裹层 [0,136][1280,2734]；控制列顶 [0,136][1280,444]（齿轮/快门中心 (640,311)/影库）、芯片行 [0,444][1280,665]、取景 [0,665][1280,2398]、参数纵栏底 [0,2398][1280,2734]（快门外环 (640,311)，参数/芯片列中心 x=640——#15 居中 bug2 两方向均过）。angle=90 镜像——参数纵栏顶 [0,136][1280,471]、芯片 [0,2205][1280,2426]、控制列底 [0,2426][1280,2734]（快门 (639,2559)、齿轮 [1084,2482][1238,2636]、影库 [41,2482][195,2636]）。
- **验证矩阵（全过）**：check arkts 0 错（warning 基线 21 = 19+ACCELEROMETER×2 良性）；竖屏回归逐像素一致（光圈 [125,164][196,205]、f/5.6 y=212、芯片 y=2203/2220）；双向旋转完整周期 0→270→0→90→0（angle 日志 17:38:18.289/17:41:33.808/17:41:59.330/17:43:23.528）；**旋转态拍摄两方向链通**——angle270 tap (640,311) → `OP 0x100e txid=3146` → mock `ObjectAdded handle=0x00010006` → 回显缩略图 [847,707][1183,1043]+竖排 `DSC_0001.JPG` [1197,758][1238,992]；angle90 tap (639,2559) → `txid=9042` → `handle=0x00010007`；旋转回竖屏后回显归位 [953,2119][1187,2160]；稳定性——pid 26435 全程未变（多轮旋转+两次拍摄+沉浸部署），faultlog 仅 Bug 5 两条旧档零新增。
- **验证技巧沉淀**：条带颜色用 PowerShell `System.Drawing` GetPixel 像素采样（截图 1280×2832）；`hilog -x -t 20` 无效（`-t` 是日志类型非条数/时间）→ `hilog -x | Select-String`；拍摄链路对账以 hilog `A04e31/PtpSession: OP 0x100e txid=N` 实时为准，mock_v3_run.log（stdout 块缓冲不实时 flush）用 Select-String 检索 `0x100E|ObjectAdded` 复核。
- **遗留项**：①真机加速度计实测（模拟器 rotate 驱动虚拟加速度，真机握持/平放/快速翻转的阈值与防抖表现待验）；②真机刘海/圆角边缘避让（沉浸式后左右边缘同伸入，cutout 处理 TODO）；③#14/#15 遗留项不变（0x5008 标定/Bug 4/真机复验）。

### 记录 #17：横屏左参数纵栏居中 + ISO content 全局去前缀（2026-12-01，模拟器 + mock_v3.6 回归）

- **背景（用户反馈）**：①横屏左参数纵栏（光圈/快门/ISO/EV）title 与 content 需沿栏中线居中（原左对齐 + padding 16vp 贴左缘）；②ISO 项 content 不必拼 `ISO ` 前缀（title 已是 ISO）——用户批准竖屏同步去前缀。
- **实现（RemoteControlPage.ets 三处）**：①`formatPropValue` EXPOSURE_INDEX 分支 `return 'ISO ' + value` → `return value.toString()`——`'ISO '` 前缀全库单点消费（grep 实证），一处改动竖屏 `paramsItems`/横屏 `paramsRailItems` 经 `pv.display` 自动同步，无需 rail 局部剥离函数；②横屏 rail 容器（landscapeLayout 内）`alignItems` Start→Center + 删 `padding({ left: 16 })`（保留会把中线右移至 56vp 非真居中）；③`paramsRailItems` 项体 `alignItems` Start→Center——每 item Column 自适应包宽被容器居中，8 条文本（4 title + 4 content）中线统一落在栏宽 48vp。竖屏 `paramsItems` 本就是 Center（L388）不动。
- **几何实测（居中前后）**：angle=90 rail 条带 [0,136][1280,471]——8 条文本 y 中心全 ≈304（条带中线 303.5，偏差 ≤1px；原贴缘偏置）；angle=270 条带 [0,2398][1280,2734]——y 中心全 ≈2566（中线 2566 **零偏差**）；文本组沿栏长向居中（组中心 x=640）。竖屏 ISO content 新基准 **"100" [757,212][843,269]**（列中心 x=800 精确居中，原 "ISO 100" [711,212][890,269] 退役）；其余竖屏基准逐像素不变。
- **验证矩阵（全过）**：build 0 错 19 warning（≤21 基线）；旋转全周期 90→0→270→0（启动即 90 见下条），竖屏基准两次访问复现；pid 30154 全程未变；faultlog 零新增（仍 Bug 5 两条旧档）。截图存证 `.deveco/rot90_centered.jpeg`、`rot270_centered.jpeg`。
- **模拟器 quirk（非 app 缺陷）**：上轮末设备竖屏（angle=0 日志+dump 双确认），本轮 app 重启后传感器即报 angle=90——模拟器虚拟方向在会话间不持久/复位为横置；app 侧追踪正确（四态 angle 日志 + dump 布局逐一吻合），佐证传感器链路可靠。
- **遗留项**：同 #16（真机加速度计标定/刘海避让/0x5008/Bug 4）。

### 记录 #18：影库六项升级——预览质量四档/有界解码/相册式预览页/排序加固/存图库/返回手势（2026-12-01，计划 Rev.2）

- **范围（六需求 + Rev.2 用户三点调整）**：①大图预览质量四档（低/中/高/原图，默认"中"；设置子页 `PreviewQuality` 单选 + `conn.previewQuality @Trace`，仿 prefFps 模式）；②缩略图 ≤512px 有界解码（`ObjectStore.decodeCapped`：`getImageInfo` 显式算双维 `desiredSize`，仅缩小绝不放大——防尼康 160×120 内嵌缩略图被放大发糊）；③相册式全屏预览页 `PhotoPreviewPage`（Swiper+LazyForEach 切页、双击 1x↔2.5x animateTo、捏合 1–5x、放大后单指平移钳位、单击切换沉浸 chrome、底部 #99000000 半透明"查看原图"按钮 + 右下角 ↓ 单张保存按钮）；④排序加固（captureDate 新→旧 + 日期缺失/同刻句柄新→旧兜底）；⑤批量/单张保存系统图库（`util/PhotoSaver`，每次必弹系统确认、拒绝不保存）+ 设置页"图片下载位置：系统图库"只读行；⑥预览独立压栈 NavDestination → 全面屏返回手势天然仅关预览（旧遮罩预览全删，`onBackPressed` 回归纯 pop）。
- **批量保存 API 研究结论（需求 ⑤ 前置，本地 d.ts 核对）**：`showAssetsCreationDialog`（API 12+）**原生支持多文件一次弹窗**——传 srcFileUris + PhotoCreationConfig 数组，用户同意返回**已创建的可写 URI 列表（应用需自行 fileIo fd 级写入，非系统自动拷贝）**，拒绝返回空列表；单批上限 100（超出自动分批、每批各弹一次）；config.title 无扩展名、1–255 字符、含 15 个禁字符（实现统一替换 `_`）；返回数组内失败项以错误码字符串（如 '-3006'）占位，`indexOf('://') < 0` 判失败。**不存在**面向三方应用的免确认静默批量（`WRITE_IMAGEVIDEO` 为 system_basic/ACL 受限开放）——且用户明确要求每次必弹，静默路径彻底排除；`module.json5` 中 `WRITE_IMAGEVIDEO` 声明保留但运行时永不请求。
- **手势仲裁设计（本次最高风险项）**：Image 与全屏透明接手 Column **对称挂载同一组手势**（Tap×2/Tap×1/Pinch，接手层独有 Pan），接手层 `hitTestBehavior(zoomScale > 1 ? HitTestMode.Default : HitTestMode.None)`——未放大时不参与命中（横滑交 Swiper），放大后接手平移/点按/捏合；`Swiper.disableSwipe(pvZoomed)` 双保险。手势回调统一 `GestureEvent`（scale/pinchCenterX/Y/offsetX/offsetY 均为其字段，gesture.d.ts L1128-1152；PinchGesture.onActionStart/Update/End 同型 L1832-1854）；pinchCenter vp→组件内百分比跟手（`.scale({ centerX: 'xx%' })`），不可用(-1)退化为组件中心。平移钳位：`containScale = min(viewW/imgW, viewH/imgH)`（vp/px 在比值中消元），`maxX = (dispW − viewW) / 2`。
- **`ctx.pathInfo.param` 为 SDK unknown 类型**（navigation.d.ts L436 `param?: unknown`）：`const p = ctx.pathInfo.param` 赋值即触发 arkts-no-any-unknown——规避：**不落局部变量**，`typeof ctx.pathInfo.param === 'number'` 直接属性收窄。
- **LRU 所有权纪律**：LOW 档 `pvPm` = 网格 LRU 的 thumb pm（所有权归网格）**不入预览 LRU**——`aboutToDisappear`/驱逐时若误 release 会击穿网格缩略图；预览 LRU 容量 3（前/当前/后，`Map` 插入序淘汰），驱逐防御性跳过当前显示项；forceOriginal 升级不清 `pvPm`（中/高质画面保持、按钮转圈）→ 完成后在同一同步块内覆盖 LRU 条目 + 替换 `pvPm`（release 与重赋值同帧，无闪烁窗口）。
- **批量保存集成（GalleryPage）**：`startBatchDownload` 先探 cache 文件存在（`DownloadTask.safeName` 改 public static 拼路径）——已存在直接进待保存集（此前保存被拒/预览已下载的原文件复用不重传）；pumpBatch 串行下载收集路径，队列耗尽 `finishBatch` → `PhotoSaver.saveToGallery` 一次系统弹窗批量保存 → 成功删除已保存临时文件 + toast 计数；拒绝 toast"已取消保存，文件保留在应用缓存"；失败项留缓存。预览页 ↓ 单张保存同弹窗（缓存命中即弹，低档先下载原图）。
- **回归**：`devecocli check arkts` 涉改 11 文件 0 错（唯一报错即上述 param unknown 项，修复后全绿）；`devecocli build` SUCCESS（4.2s）；warning 基线内（getContext 废弃/INTERNET 声明均为既有模式）。
- **遗留项（真机联调）**：①手势真机调优（接手层 hitTestBehavior 切换手感、单击 ~300ms 双击仲裁延迟为系统相册同款）；②捏合中心跟手实测（模拟器双指注入受限）；③"原图"档 24MP≈96MB 内存峰值观察（LRU=3 时 ≈288MB，低内存告警则降为仅当前页保留原图）；④mock 批量保存链路验证（模拟器 `showAssetsCreationDialog` 可用性待验）；⑤排序兜底在空日期/同秒场景真机数据回填。

### 记录 #19：libgphoto2 鸿蒙移植调研与可行性评估（2026-12-01，技术情报归档，暂不启动 PoC）

- **调研背景**：评估社区是否已有 libgphoto2 的 HarmonyOS 移植、与本项目自研 PTP/IP 栈相比是否更优。
- **社区移植现状（三源交叉验证：Gitee/GitHub 仓库级搜索、TPC 三方库收录清单、仓库目录实读）**：OpenHarmony 官方三方库体系**已收录** libgphoto2——`openharmony-sig/tpc_c_cplusplus` 仓库 `thirdparty/libgphoto2`（LYCIUM 交叉编译配方 HPKBUILD，华为 luozhu 贡献；Gitee/GitHub 仓库级搜索均为 0 结果的原因：它是仓库内目录而非独立仓库；ohpm 无对应包）。关键事实：上游 v2.5.31（2023）/LGPL-2.1/armeabi-v7a+arm64-v8a/autotools 无补丁/依赖 libtool+jpeg+libxml2（**无 libusb**）/验证环境 RK3568 开发板 + OpenHarmony 3.2 Release（非手机形态 HarmonyOS NEXT）/无 NAPI 绑定/无真机相机验证记录（测试脚本自注 "The test must be on an OpenHarmony device!"）。
- **照抄现配方的四个硬伤**：①PTP/IP 未启用——libgphoto2 的 Wi-Fi 传输需 `./configure --enable-network` 显式开启，HPKBUILD 未传该参数，现成产物 ptpip 不可用；②无 libusb，USB 主路径（PC 端 gphoto 主流用法）不可用；③camlibs（40+ 相机驱动 so，libltdl dlopen 运行时加载）在官方 hap 集成文档 CMake 示例中未打包，照抄会运行时找不到驱动；④v2.5.31（2023）不认识 Z50II（2024 机型），上游无该机型任何验证记录。
- **与自研栈对比结论**：对"Z50II Wi-Fi 遥控"目标，自研 ArkTS 栈全面占优——功能 100% 覆盖且经字节级真机验证（小端数据集、会话串行、DevicePropDesc 双值+u16 枚举 count、LiveView buffer SOI 截取）+ mock 相机 v3.6 回归体系 + 零 FFI/native 崩溃域 + 深度 UI 集成；引入 libgphoto2 需重做全部验证且对当前目标收益趋近零。libgphoto2 的实质价值 = **多品牌扩展**（ptp2 驱动覆盖佳能/索尼/富士等 2000+ 机型）。
- **移植成鸿蒙 HAR 包的可行性（若未来启动）**：✅ 可行，路线 6 步——WSL2 + Linux 版 OHOS NDK 环境（Windows 主机走 WSL2，LYCIUM 需 Linux）→ 改 HPKBUILD 加 `--enable-network` 重编 → camlibs 打包策略（见产品决策约束）→ NAPI 最小绑定（openCamera/listFiles/downloadFile/capture/getConfig + Index.d.ts）→ HAR 打包（libs/arm64-v8a/*.so + Index.d.ts + oh-package.json5）→ Z50II PTP/IP 真机联调。工作量粗估 2~3 周单人。
- **四大 PoC 风险**：①Z50II PTP/IP 握手——上游 ptpip 驱动对尼康新机型无验证，第一优先验证 GetDeviceInfo 连通；②OHOS 运行时 dlopen 加载 camlibs 的沙箱来源限制——需从 hap `libs/` 打包并以 nativeLibraryDir 注入 CAMLIBS/IOLIBS 路径冒烟；③LGPL-2.1 合规——动态链接方式可上架 AppGallery，需附 license 文本与源码获取途径；④Nikon liveview 经 gphoto 0x9201 preview 在 PTP/IP 上无公开验证——帧率/延迟需与自研帧控（GetLiveViewImage 10-24fps）对比实测。
- **产品决策约束（2026-12-01 用户拍板）**：**不做 camlibs 裁剪**——未来若启动移植，保留完整 libgphoto2 功能集（全部 camlibs 驱动），定位为多品牌扩展技术底座；放弃"只留 ptp2 单驱动"的体积优化方案。全量 camlibs 打包体积代价（40+ so，数 MB～十几 MB）与 hap libs/ 全量 dlopen 加载方案留待 PoC 实测。
- **决策**：暂不启动移植 PoC；本记录作为日后多品牌扩展启动时的技术情报入口（起点：`openharmony-sig/tpc_c_cplusplus` thirdparty/libgphoto2 配方；本项目 Z50II 字节级实测数据与 mock 相机体系可反向验证移植正确性）。

### 记录 #20：真机 10 BUG 修复轮——拍摄/参数显示/保存重构/预览崩溃全线修复（2026-12-02，真机实测反馈 → 修复 → 模拟器 API 26 回归）

- **背景**：真机（Mate 60 Pro + Z50II PTP/IP）实测暴露 10 项 BUG，按计划逐项修复提交（`110632d`→`9e3e26c` 共 7 commit）；真机环境暂不可用，回归改在模拟器（Mate 90 Pro，HarmonyOS 7.0.0 / API 26 = targetSdkVersion）完成。
- **BUG1 拍摄失败 0x2006 参数不支持**（`3111a6d`）：根因 0x9207 InitiateCaptureRecInMedia 缺参——补 `[1,0]`（digiCamControl/gphoto2 惯例）；拍摄改 LV 感知三级阶梯（§5 修订）；0x9207/0x90C0 响应 0xA001 DeviceBusy 自动重试 3 次 × 300ms。
- **BUG2 快门显示 1/3333**（`25360e0`）：0x500D 上报真实曝光时长（0.1ms 单位）与标称档有机械误差——新增 `util/ShutterTable`：尼康 1/3 档完整阶梯（秒档 30…1s 共 16 档 + 分数档 1/1.3…1/8000 共 38 档），|log2(实测/标称)| ≤ 0.25EV 吸附，未命中回退实测直算。验算锚点：0.30ms→1/3200、33.3ms→1/30、30000ms→30s、2500ms→2.5s。
- **BUG3 Auto ISO 仅报基础值**（`9e3e26c`）：0x500F 在 Auto ISO 下只返回基础 ISO（机内实际可用更高），协议层限制非缺陷——连接时打印 DevicePropsSupported dump（`支持属性码(N): 0x…`）供 Wi-Fi 支持面标定，显示限制已文档化（§4）。
- **BUG4 焦段 1600mm**（`ff7f26d`）：0x5008 单位为 **0.01mm**（1600 → 16.0mm），显示改 ÷100 一位小数（§4 回填）。
- **BUG5-7 对焦模式未映射**（`ff7f26d`）：0x500A 尼康私有枚举 `0x8010`/`0x8011`/`0x8012` → AF-S/AF-C/AF-A（§4 回填）。
- **BUG8 白平衡未映射 + 文案**（`ff7f26d`）：0x5005 枚举补全——标准段 case 4→晴天、case 9→背阴（对齐机内中文菜单措辞）；尼康私有段 `0x8010`–`0x8018` 按 gphoto2 `ptp.h PTP_NIKON_WB_*` 对齐：0x8010 自动 / 0x8011 白炽灯 / 0x8012 荧光灯 / 0x8013 晴天 / 0x8014 闪光灯 / 0x8015 阴天 / 0x8016 背阴 / 0x8017 选择色温 / 0x8018 手动预设。
- **BUG9 NEF 保存失败**（`12cf2b3`）：保存链路全量重写为「用户目录文件复制」——弃 `photoAccessHelper` 图库入库（NEF 不受支持），改 `DocumentViewPicker.select()` + `DocumentSelectMode.FOLDER`（枚举 FILE=0/FOLDER=1/MIXED=2，`maxSelectNumber=1`）由用户选目录，`fileIo` fd 级拷贝，重名 `' (n)'` 后缀。**API 考古结论**（SDK 文档缺位，实测/d.ts 核对）：①`picker.FolderPicker` 不存在；②`DocumentViewPicker.selectFolder()` 在 targetSdk 26 SDK 不存在（编译报错验证）；③`fileShare.persistPermission` 需 `FILE_ACCESS_PERSIST` 受限权限（不在开放权限列表，三方不可用）→ 目录授权为**临时授权**（应用/设备重启失效），URI+目录名存偏好仅同会话复用，`probeDir`（`openSync` 只读探测）失效自动清偏好重弹选择器。设置页新增「文件保存位置」卡片（可重选）；`WRITE_IMAGEVIDEO` 权限及 `perm_write_image_reason` 随之移除（权限最小化，docs/02 §9 / docs/04 C6 同步）。
- **BUG10 预览 release of undefined 闪退**（`110632d`）：下载失败/取消清理半成品缓存 + `isCacheComplete`（`stat.size === ObjectItem.size`）完整性校验（loadPreview 建源双重校验损坏重下、三处复用点改判缓存完整、预览 pm 判空守卫、格子点击双推守卫）。
- **回归**：`devecocli check arkts` 全量 34 文件 0 错；`devecocli build` SUCCESS（仅基线 warning：getContext 废弃 / INTERNET 声明）；模拟器 Mate 90 Pro 安装启动 Smoke: PASS（启动链 onCreate → onWindowStageCreate → "Succeeded in loading the content."，无新 jscrash——crash 目录仅存 2026-12-01 修复前旧档案）；启动页截图经多模态识别确认向导页正常渲染（三步骤卡 + 「开始连接」按钮 + 排障提示）。
- **遗留（真机校准清单，10 项，环境恢复后执行）**：①快门标称吸附对照机内 LCD 逐档验证；②0x5008 焦段变焦跟动（16-50mm 镜头全程）；③AF-S/AF-C/AF-A 机顶拨杆切换映射；④WB 私有段 0x8010–0x8018 逐档对照机内菜单；⑤Auto ISO 基础值行为确认（Auto ISO 开/关）；⑥拍摄阶梯三级走查（LV 内/外各触发一次，日志核对）；⑦NEF 保存后 PC 端可读性；⑧DeviceBusy 重试触发场景（连拍/写卡中）；⑨预览崩溃回归（断连/取消下载路径复测）；⑩propsSupported dump 与 §4/§5 表对照回填。


# Implementation Plan: 侧边收起页签栏 + 拍摄页布局重排与相机状态行

**Input**: Feature specification from `spec/sidebar-tabs-camera-status/spec.md` (Rev.2)

## Summary

为遥控拍摄应用实现三项关联增强：(1) 进入连接态拍摄页时，底部悬浮页签栏自动收起为屏幕侧缘半露把手（点按展开、拖动收起、沿缘拖动定位、智感握姿适配靠侧）；(2) 拍摄页布局重排——移除独立 AF 按钮、快门居中、取景画面与快门行之间新增相机状态行（电量/对焦模式/白平衡）；(3) 遥控拍摄完整横屏适配。

技术路径：**放弃系统 Tabs 页签栏，改为自绘浮层组件 `TabBarFloat`**——系统 Tabs 仅保留为页签内容容器（`barHeight(0)` 永久隐藏系统 bar），Index 层以 Stack 叠加自绘页签栏承载"底部展开/侧边收起/拖动"全部形态状态机；智感握姿经 `@kit.MultimodalAwarenessKit` 的 `motion.on('holdingHandChanged')`（权限 `ohos.permission.DETECT_GESTURE`）驱动把手靠侧；状态行数据走既有 `getPropDesc(0x1014)` 属性查询链 + `DEVICE_PROP_CHANGED(0x4006)` 事件刷新链；mock_v3 扩展属性描述应答与属性轮换事件广播作为模拟器验证前提。

## Technical Context

**Language/Version**: ArkTS（HarmonyOS，编译 SDK API 26；模拟器 Mate 90 Pro API 26 验证）
**Primary Dependencies**: ArkUI（`@ComponentV2`/`@ObservedV2`/`@Trace` 状态管理 V2、SymbolGlyph、Tabs/TabsController、PanGesture、animateTo）；`@kit.MultimodalAwarenessKit`（`motion` 握持手识别，API 20+）；`@kit.ArkUI`（SymbolGlyphModifier/uiMaterial）；自研 PTP over IP 协议栈（`core/ptp/`：CameraClient/CameraConnection/Datasets/PacketCodec/PtpConstants/NikonVendor）
**State Management**: 状态管理 V2（既有项目全 V2，增量工作保留 V2；沿用项目 @Builder 单对象字面量按引用传参规则）
**Storage**: 无新增持久化——页签栏收起位置/靠侧为会话级内存态（应用重启回到默认）
**Testing**: `devecocli build` + 模拟器手动回归（hdc uinput 注入手势 + dumpLayout 几何/文本验证 + hilog 断言）+ 扩展 mock 相机功能验证；无自动化单测框架
**Target Platform**: HarmonyOS Phone（模拟器竖屏验证为主；横屏运行时与智感握姿为既有真机遗留项合并）
**Project Type**: mobile-app（既有项目增量开发）
**Performance Goals**: 收起完成 ≤1s（SC-001）、展开 ≤0.5s（SC-002）、边缘吸附 ≤0.5s（SC-004）、属性事件刷新 ≤2s（SC-007）；取景帧率不回退（既有档位 15/24 帧正常达标）
**Constraints**: 模拟器无旋转/无握持检测（横屏降级代码实现+真机验证、握姿降级默认右侧无错）；手势区安全区不越界；全流程无新增 jscrash/cppcrash（SC-009）；@Builder 传参规则约束（skill 规则 16：多参数按值捕获陷阱）
**Scale/Scope**: 中型增量——新建 1 个自绘组件文件，修改 6 个应用文件 + mock 脚本扩展；不新增页面路由

## Project Structure

### Documentation (this feature)

```text
spec/sidebar-tabs-camera-status/
├── spec.md              # 需求规格（Rev.2，Phase 1 已确认）
├── plan.md              # 本文件（/spec-plan 输出）
└── tasks.md             # 任务拆分（Phase 3 生成）
```

### Source Code (repository root)

```text
entry/src/main/ets/
├── pages/
│   ├── Index.ets                  # [修改] 主入口：Tabs barHeight(0) 隐藏系统栏
│   │                              #   + Stack 叠加 TabBarFloat + motion 握持订阅
│   └── RemoteControlPage.ets      # [修改] ShootTab：删 afControl、快门居中、
│                                  #   新增 statusRow 状态行、横屏分支融入新元素、
│                                  #   底部安全区 padding 收窄
├── components/
│   └── TabBarFloat.ets            # [新建] 自绘页签栏/侧边把手组件（状态机自包含）
├── core/
│   ├── camera/CameraConnection.ets # [修改] refreshTask 扩展状态行属性刷新；
│   │                                #   断连回调触发页签栏恢复（经状态联动）
│   └── ptp/PtpConstants.ets        # [修改] PtpPropCode 新增 FOCUS_MODE 0x500A
├── model/
│   └── CameraTypes.ets             # [修改] CameraInfoModel 新增 @Trace focusModeText
│                                   #   / whiteBalanceText
entry/src/main/
├── module.json5                    # [修改] 声明 ohos.permission.DETECT_GESTURE
│                                   #   （reason + usedScene 完备形式）
└── resources/base/element/string.json # [修改] 新增权限 reason 字符串资源
（验证环境）
C:\Users\ww965\AppData\Local\Temp\deveco\nlink\
└── mock_v3.py                      # [修改] 0x1014 GetDevicePropDesc 应答表 +
                                    #   属性轮换线程 + 0x4006 事件广播
```

**Structure Decision**: 遵循既有项目架构（`pages/`+`core/`+`model/` 扁平分层，全 V2 状态管理），不迁移 MVVM。新增 `components/` 目录承载自绘页签栏组件——该组件被 Index 独占使用但语义上独立于页面（承载通用"底部栏/侧边把手"形态状态机），独立成文件避免 Index.ets 膨胀（当前 107 行，集成后状态机若内联将超 300 行）。页签栏视觉状态机、握持订阅、把手拖动全部内聚于 TabBarFloat，Index 仅做装配。

## Complexity Tracking

无 Constitution 违规——不新增项目/层级/文件冗余：1 新文件、6 修改文件均为需求直接落点。

## Research & Decisions

### D1 页签栏自绘浮层方案（核心架构决策）

**决策**：系统 Tabs 保留为页签内容容器（`TabContent` 结构、`onChange`、`TabsController` 不变），`.barHeight(0)` 永久隐藏系统 bar；Index 的 Navigation 内改用 `Stack { Tabs; TabBarFloat }`，自绘 TabBarFloat 承载全部视觉形态。

**理由**：
- 需求要求"底部胶囊 ↔ 侧边把手"的形态连续切换与拖动跟随，系统 bar 无法形态变换、无法沿缘拖动、无法控制吸附动画；
- 自绘后状态机单一，收起/展开/拖动/握姿换侧全在一个组件内闭环，避免"系统 bar 显隐 + 自绘把手"双源状态同步错误；
- `barOverlap(true)` 已使内容全屏不受 bar 高度影响，`barHeight(0)` 隐藏系统 bar 不引起内容重排。

**否决备选**：
- *条件 barHeight 切换（拍摄页 0、其他页正常）*：系统 bar 无法变成侧边把手，"展开"态在拍摄页仍需自绘把手隐藏/显示与系统 bar 显隐双向同步；`adaptToHandedness` 在系统 bar 与自绘把手两侧各说各话（bar 靠左、把手靠右的视觉割裂）；形态切换无动画。
- *HdsTabs miniBar（官方"迷你栏"）*：文档核实——迷你栏是页签栏**旁边**水平对齐的自定义区域（`barFloatingStyle.miniBar`），用于"页签栏+迷你条并排"形态，**不是**收起到屏幕侧缘的把手，与需求形态不符。
- *保留系统 bar 三页 + 仅拍摄页自绘*：同条件 barHeight 方案的双源状态问题。

**影响与代价**：自绘栏放弃系统 bar 的沉浸光感材质（`floatingStyle.systemMaterial`）与 `adaptToHandedness`；以半透明深色圆角底近似现有胶囊视觉（后续可迭代光感）；握姿改由 motion API 全自持实现（覆盖把手，属需求本意）。

### D2 TabBarFloat 状态机与自动收起规则

**决策**：TabBarFloat（`@ComponentV2`）自包含页签栏视觉状态：

| 状态字段 | 类型 | 说明 |
|---|---|---|
| `visual` | `TabBarVisual` 枚举：`BOTTOM` / `SIDE` | 底部悬浮展开 / 侧边收起 |
| `side` | `Side` 枚举：`LEFT` / `RIGHT` | 收起靠侧（默认 RIGHT） |
| `handleY` | number (vp) | 把手垂直位置（默认屏幕中下部） |
| `dragging` | boolean + 临时偏移 | 拖动中间态 |

**输入**（@Param）：`currentIndex`、`isOnline`（连接态）、`holdingSide`（握持侧，可选）、`tabsController`（引用）。**输出**（@Event）：点按页签 → `tabsController.changeIndex(i)` → Tabs `onChange` → Index 更新 `currentIndex` → TabBarFloat `@Monitor('currentIndex')` 联动（单向链，无回环）。

**自动收起规则**（FR-001~005 映射）：
- `currentIndex === 0 && isOnline` **进入**（值变化事件）→ `visual = SIDE`（1s 内，SC-001）；
- 用户点把手 → `visual = BOTTOM`（手动展开，停留拍摄页期间保持展开，不重复自动收起）；
- `currentIndex !== 0 || !isOnline` → 立即 `visual = BOTTOM`（切页/向导态恢复，FR-003/004/005）；
- 断连（isOnline false）→ 立即 BOTTOM（FR-005，拍摄页变向导需完整导航）。

### D3 智感握姿（FR-008）——motion 订阅与降级链

**决策**：Index `aboutToAppear` 订阅 `motion.on('holdingHandChanged')`（`@kit.MultimodalAwarenessKit`，API 20+），回调更新 `holdingSide` 传入 TabBarFloat；把手靠侧 = 握持手侧（`LEFT_HAND_HELD`→LEFT、`RIGHT_HAND_HELD`→RIGHT、`NOT_HELD`/`BOTH_HANDS_HELD`/`UNKNOWN_STATUS`→保持当前侧）；`aboutToDisappear` 反订阅。

**降级链**（模拟器/不支持机型，Edge 与 Story 6 验收）：`canIUse('SystemCapability.MultimodalAwareness.Motion')` 预检 → 不支持则不订阅，默认右侧；订阅仍 try/catch（`BusinessError` code 801 能力不支持 / 201 权限拒绝 → 记日志、默认右侧，无崩溃）。

**权限**：module.json5 声明 `ohos.permission.DETECT_GESTURE`，按完备形式带 `reason`（string 资源）+ `usedScene`（EntryAbility / 进入拍摄页时机）——官方 motion 指南示例两处声明形式不一致（一处省略 reason/usedScene、一处完整），取完备形式最稳妥；授权方式文档未在开放权限列表检索到该条目（列表文档截断），实现时若发现为 user_grant 且运行时报 201，按 201→降级处理（不弹权限打扰流程，把智感握姿定位为"有能力则增强"）。

**约束记录**（文档核实）：该能力部分机型才支持（设置中"智感握姿"开关）、需亮屏解锁、保护壳 ≤3mm、五指自然握持——真机行为差异大，模拟器仅验证降级路径（默认右、无错）。

### D4 状态行数据链（FR-011~014）

**决策**：
- **电量**：复用既有 `CameraInfoModel.batteryPercent`（`@Trace`）——CameraConnection.refreshTask 连接时经 `getBatteryLevel()`（getPropDesc 0x5001）写入；0-100 外按不可用显示 `--`（Edge 约定）。
- **对焦模式/白平衡**：`CameraInfoModel` 新增 `@Trace focusModeText: string = '--'`、`@Trace whiteBalanceText: string = '--'`；ShootTab 激活时（isTabActive && isOnline）执行状态刷新任务：`client.getProp(PtpPropCode.FOCUS_MODE)` / `getProp(PtpPropCode.WHITE_BALANCE)` → 取 `PropDescParsed` 的**文本当前值**写入（相机上报文本直显，app 不做语义翻译，FR-014；文本为空显示 `--`）。
- **属性变化刷新**（FR-013）：`onCameraEvent` 的 `DEVICE_PROP_CHANGED(0x4006)` 处理扩展——除既有 `refreshProps()`（参数条）外，并行触发状态行重查（对焦/白平衡 getProp + 电量 getBatteryLevel），2s 内完成（SC-007）。事件频率低，全量重查简单可靠，不做按 propCode 定向分派。
- **协议常量**：`PtpPropCode` 新增 `FOCUS_MODE = 0x500A`（WHITE_BALANCE 0x5005、BATTERY_LEVEL 0x5001 既有）。

**解析依据**：`CameraClient.getProp → getPropDesc → Datasets.parsePropDesc`（0x1014 应答，含 dataType/当前值；STR dataType 的 currentString 已支持）——mock 用 STR dataType 直接上报文本（'AF-C' 等）；真机若为 U8 枚举则显示解析所得枚举当前值文本，尼康 0x500A 枚举文本形态属真机遗留验证（spec Open Question，不影响本链路实现）。

### D5 拍摄页布局重排（FR-009/010/015~017）

**决策**：
- **竖屏**（Column）：`paramBarPortrait` → `liveContent Stack (layoutWeight 1)` → **`statusRow`（新增）** → `controlsBar`（仅快门，居中，删 afControl）。快门行内快门按钮 `justifyContent: center` 水平居中（SC-005 几何验证）。
- **横屏**（Stack 浮层）：`liveContent`（铺满）→ `capturedOverlay` → `toastOverlay` → `paramBarOverlay`（浮顶，既有）→ **`statusRowOverlay`（新增，融入浮底区）** → `controlsOverlay`（快门居中，删横屏 afControl）。
- **删 AF 按钮**：移除 `afControl` @Builder 及其调用（竖屏 controlsBar 与横屏 controlsOverlay 两处）；点画面对焦（liveContent 的 Image onClick doAfDrive）原样保留（FR-010）。
- **底部安全区收窄**：收起态无胶囊遮挡，controlsBar 底部 padding 由 `FLOATING_BAR_CLEARANCE`（96vp）收窄至约 40vp（手势条安全区）；展开态用户主动唤出页签栏属临时操作（目的为切页签），短暂遮挡可接受，不做动态 padding。
- **statusRow 芯片**：三个芯片（电量=Symbol 电池图标+百分比文本；对焦模式文本；白平衡文本），半透明深色底白字，与参数条芯片同风格；横竖屏同一 @Builder 复用（参数条既有 paramBarPortrait/paramBarOverlay 双形态先例，状态行单形态直排即可）。
- **旋转**：沿用 RemoteControlPage 既有 landscape 判定分支，新元素全部进入两分支（SC-008 代码审查点）；把手位置旋转后 clamp 到新合法范围（收起态保持收起，Edge 约定）。

### D6 拖动交互设计（FR-006/007）

**决策**：
- **展开态栏拖动收起**：底部展开栏挂 PanGesture——拖动中栏体跟手（临时偏移），松手判定水平位移朝向与到达：朝左/右缘位移超过阈值（屏宽相关，约半屏减栏宽）→ 收起吸附该侧（0.5s 内，SC-004）；未达阈值 → animateTo 回弹底部原位（FR-006 回弹分支）。
- **收起态把手沿缘拖动**：把手挂 PanGesture，垂直位移跟手，位置 clamp 合法范围（顶部参数条下缘 ~ 底部快门行上缘，横竖屏各自计算），松手停留（FR-007）。
- **手势优先级**：TabBarFloat 位于 Stack 最上层，命中区域天然优先消费；把手区域外点按穿透到取景画面对焦（Edge 约定），以 hitTestBehavior/组件层级保证，无需手势仲裁代码。
- **拖动中导航事件**（Edge）：切页签/推子页 → 输入态变化令拖动上下文失效，拖动取消按目标形态渲染（状态机由 @Monitor 输入驱动，天然收敛）。
- **拍摄互不干扰**（Edge）：收起/展开/拖动仅操作 TabBarFloat 自身状态，不触碰 CameraConnection 事务。

### D7 mock_v3 扩展（FR-018，验证前提）

**决策**：mock_v3 新增：
- **0x1014 GetDevicePropDesc 应答表**：按 `Datasets.parsePropDesc` 的解析格式（实现时对照 PacketCodec 逆推编码）构造 DevicePropDesc 数据包——电量 0x5001（U8，范围 0-100，当前值轮换起点）、对焦模式 0x500A（STR 枚举集合 ['AF-C','AF-S','MF']，当前 'AF-C'）、白平衡 0x5005（STR 枚举 ['Auto','Daylight','Cloudy','Incandescent']，当前 'Auto'）、曝光四项 0x5007/0x500D/0x500F/0x5010（既有语义，补齐描述应答——顺带使参数条从 `--` 变为可显示值，扩展现有验证覆盖）。
- **属性轮换线程**：周期（约 5s）轮换对焦模式与白平衡当前值、周期（约 15s）微调电量，每次变化经事件通道广播 `DevicePropChanged(0x4006)` 事件（data 含 propCode）驱动 app 刷新验证（SC-007）。
- 事件格式与既有 0x400D/0xC101 事件通道一致（复用事件会话）。

### D8 实施顺序

1. **mock_v3 扩展**（独立可先行，全部后续验证的前提）；
2. **协议/模型层**：PtpPropCode + CameraInfoModel + CameraConnection 状态行刷新链（D4）；
3. **TabBarFloat 组件 + Index 集成**：组件状态机（D2）、拖动（D6）、motion 订阅与权限（D3）、Index Stack 化（D1）；
4. **RemoteControlPage 布局重排**：删 AF/快门居中/statusRow/横屏融入/padding（D5）——依赖步骤 2 的模型字段；
5. **验证**：build + 模拟器回归（Phase 3 验证范围 question 决定 build-only / build+UI）。

步骤 3 与 4 在步骤 2 完成后可并行（互不依赖）；顺序执行亦可。

### D9 验证策略

- **构建**：`devecocli build` 零错误（ArkTS strict 全过：无 any/未知类型、@Builder 传参规则、@ComponentV2 装饰器纪律）。
- **模拟器功能回归**（mock 扩展后）：连接 → 进入拍摄页收起（dumpLayout 验证把手几何离开底部、TabBar 容器消失）→ 点把手展开 → 切影库/设置恢复底部 → 拖动注入收起/沿缘定位 → 状态行三芯片文本与 mock 上报一致 → mock 轮换后事件刷新（dumpLayout 文本复验）→ 快门居中几何验证（SC-005）→ 无 AF 按钮 → 点画面对焦日志（0x90C1）→ 拍摄流程 → 断连恢复底部 → faultlog 无新增（SC-009）。
- **降级验证**：模拟器握持不可用 → 把手默认右侧、hilog 无崩溃、canIUse 分支日志。
- **横屏**：代码审查两分支全元素覆盖（SC-008）+ 竖屏全量回归；运行时验证留真机遗留项。
- **验证范围**：Phase 3 验证选择 question 决定 tasks.md 验证阶段内容（build-only / build+UI）。

## Data Model

### TabBarFloat 状态（新）

| 字段 | 类型 | 默认 | 说明 |
|---|---|---|---|
| visual | TabBarVisual（枚举 BOTTOM/SIDE） | BOTTOM | 底部悬浮 / 侧边收起 |
| side | EdgeSide（枚举 LEFT/RIGHT） | RIGHT | 收起靠侧（握姿可变） |
| handleY | number（vp） | 屏高中下部分位 | 把手垂直位置 |
| dragging | boolean | false | 拖动中间态标记 |

### CameraInfoModel 扩展（既有 @ObservedV2 类新增字段）

| 字段 | 类型 | 默认 | 写入方 |
|---|---|---|---|
| focusModeText | string（@Trace） | '--' | ShootTab 状态刷新任务（getProp 0x500A 文本值） |
| whiteBalanceText | string（@Trace） | '--' | ShootTab 状态刷新任务（getProp 0x5005 文本值） |
| batteryPercent | number（@Trace，既有） | -1 | CameraConnection.refreshTask / 事件重查（0-100 外显示 '--'） |

### PtpPropCode 扩展（既有常量类新增）

| 常量 | 值 | 用途 |
|---|---|---|
| FOCUS_MODE | 0x500A | 对焦模式属性查询（标准 PTP 属性码） |

### mock 属性描述表（mock_v3 新增数据）

| propCode | dataType | 枚举/范围 | 当前值 | 轮换 |
|---|---|---|---|---|
| 0x5001 电量 | U8 | 0-100 | 87 | ~15s 步进 |
| 0x500A 对焦 | STR | AF-C / AF-S / MF | AF-C | ~5s 轮换 |
| 0x5005 白平衡 | STR | Auto / Daylight / Cloudy / Incandescent | Auto | ~5s 轮换 |
| 0x5007/0x500D/0x500F/0x5010 | 既有语义 | 既有档位 | 固定值 | 不轮换 |

## Contracts & Interfaces

### TabBarFloat 组件接口（新建，Index 消费）

- **@Param 输入**：`currentIndex: number`（当前页签）、`isOnline: boolean`（连接态）、`holdingSide: EdgeSide | null`（握持侧，null=未识别保持）、`controller: TabsController`（页签切换句柄）、`isLandscape: boolean`（横屏标记，clamp 范围切换）。
- **@Event 输出**：无独立事件——页签切换经 `controller.changeIndex(index)` 直达 Tabs，形态联动经 @Monitor(currentIndex/isOnline) 内部驱动。
- **页签项数据**：组件内声明只读数组（图标 Resource + 文案 string + 页签索引），页签 0 动态图标文案逻辑（未连接 wand_and_stars '连接向导' / 已连接 camera '拍摄'）由 `tabZeroBar` 迁入。

### Index 集成契约（修改）

- Navigation 内 `Stack { Tabs(…barHeight(0)…); TabBarFloat(…) }`；
- 移除：`floatingStyle` 构造、`barFloatingStyle`/`barOverlap` 保留（barOverlap 与内容布局无副作用可一并清理，实现时确认无回归后删除）、`tabZeroBar`/`barOf` 迁入 TabBarFloat；
- 保留：`onChange` → onTabChanged（切离拍摄页签停取景流逻辑不变）、`isOnline()`；
- 新增：`holdingSide` @Local + motion 订阅/反订阅（D3）。

### ShootTab 状态行刷新契约（RemoteControlPage 修改）

- 新增 `refreshCameraStatus()`（私有异步）：并行 `getProp(FOCUS_MODE)`/`getProp(WHITE_BALANCE)`/`getBatteryLevel()` → 写 CameraInfoModel 三字段；任一失败单独 catch 置 '--' 不影响其余（FR-012）。
- 调用时机：激活进入（isTabActive && isOnline）一次 + `DEVICE_PROP_CHANGED` 事件时（与 refreshProps 并行）。
- 新增 `statusRow` @Builder：三芯片 Row，读 `conn.cameraInfo` 三字段直显。

### CameraConnection 扩展契约（修改）

- refreshTask 既有电量/存储逻辑不变；
- `DEVICE_PROP_CHANGED` 事件分发现状（ShootTab onCameraEvent 消费）不变，仅消费侧扩展；
- 断连 → isOnline false → TabBarFloat @Monitor 自动恢复底部（无需 CameraConnection 新增接口）。

### mock_v3 协议扩展契约（验证环境）

- 0x1014 请求应答：入参 propCode → 查描述表 → DevicePropDesc 数据包（字段序/编码对照 Datasets.parsePropDesc 逆推，实现时以单元自测对拍）；
- 0x4006 事件：轮换线程属性变化时推送（事件 data 编码 propCode），复用既有事件会话通道；
- 既有 0x9201/0x9202/0x9207/0x90C0/0x1015/0x2005 等行为不变。

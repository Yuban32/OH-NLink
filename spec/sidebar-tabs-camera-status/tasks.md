# Tasks: 侧边收起页签栏 + 拍摄页布局重排与相机状态行

**Input**: Design documents from `spec/sidebar-tabs-camera-status/`（spec.md Rev.2 + plan.md）
**Prerequisites**: plan.md（已确认）、spec.md（已确认）
**Tests**: 未要求 TDD/自动化测试——验证以模拟器手动回归 + dumpLayout 几何/文本验证 + hilog 断言进行（验证范围：build+UI）。

**Organization**: 任务按用户故事分组（US1~US6，P1→P2→P3），每故事可独立实现与验证；实现为单代理顺序执行，[P] 标记理论上可并行（不同文件、无未完成依赖）。

## Format: `[ID] [P?] [Story] Description`

- **[P]**: 可并行（不同文件、无依赖）
- **[Story]**: 所属用户故事（US1~US6，映射 spec.md）
- 描述含精确文件路径

## Path Conventions

- **应用源码**: `entry/src/main/ets/` 下相对路径（pages/core/components/model），相对 `{PROJECT_ROOT}` = `J:\Development\HarmonyOS\OH-NLink`
- **资源配置**: `entry/src/main/module.json5` 与 `entry/src/main/resources/base/element/`
- **验证环境（mock）**: 绝对路径 `C:\Users\ww965\AppData\Local\Temp\deveco\nlink\mock_v3.py`（工作区外 PC 侧工具，启动命令 `python -u mock_v3.py --port 15740`）
- **文档**: `docs/` 相对 `{PROJECT_ROOT}`

---

## Phase 1: Setup (Shared Infrastructure)

- [x] T001 基线构建确认：工作区干净状态下执行 `devecocli build` 成功，作为后续改动归因基线（当前 HEAD=467783a）— J:\Development\HarmonyOS\OH-NLink\entry

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: US3 状态行数据链的协议/模型地基 + mock 验证环境扩展；全部完成后用户故事实现开始。

- [x] T002 [P] PtpPropCode 新增对焦模式常量 `FOCUS_MODE = 0x500A`（标准 PTP 属性码；WHITE_BALANCE 0x5005 / BATTERY_LEVEL 0x5001 既有）— entry\src\main\ets\core\ptp\PtpConstants.ets
- [x] T003 [P] CameraInfoModel（@ObservedV2）新增 `@Trace focusModeText: string = '--'` 与 `@Trace whiteBalanceText: string = '--'`（电量复用既有 batteryPercent）— entry\src\main\ets\model\CameraTypes.ets
- [x] T004 [P] mock_v3 新增 0x1014 GetDevicePropDesc 应答：属性描述表（电量 0x5001 U8 范围 0-100 / 对焦 0x500A STR 枚举 ['AF-C','AF-S','MF'] / 白平衡 0x5005 STR 枚举 ['Auto','Daylight','Cloudy','Incandescent'] / 曝光四项 0x5007、0x500D、0x500F、0x5010 既有语义补齐），数据包编码对照 Datasets.parsePropDesc 解析格式逆推，连接后以单次查询自测对拍 — C:\Users\ww965\AppData\Local\Temp\deveco\nlink\mock_v3.py
- [x] T005 mock_v3 新增属性轮换线程 + 事件广播：对焦/白平衡约 5s 轮换、电量约 15s 步进，每次变化经既有事件通道推送 DevicePropChanged(0x4006)（事件 data 含 propCode）；既有 0x9201/0x9202/0x9207/0x90C0/0x1015/0x2005 行为不变（依赖 T004）— C:\Users\ww965\AppData\Local\Temp\deveco\nlink\mock_v3.py

**Checkpoint**: 协议常量、模型字段、mock 属性应答与轮换事件就绪，US3 数据链可验证。

---

## Phase 3: User Story 1 - 拍摄页页签栏自动收起与展开 (Priority: P1) 🎯 MVP

**Goal**: 进入连接态拍摄页签后底部页签栏自动收起为侧边把手（≤1s），点按展开回底部悬浮（≤0.5s），切非拍摄页签/向导态/断连恢复底部形态。
**Independent Test**: 连接 mock → 进拍摄页 dumpLayout 验证把手离开底部、底部栏容器消失（SC-001/002/003）→ 点把手展开 → 切影库/设置恢复 → 断连恢复。

- [x] T006 [US1] 新建 TabBarFloat 组件（@ComponentV2）：定义 TabBarVisual（BOTTOM/SIDE）与 EdgeSide（LEFT/RIGHT）枚举及状态字段（visual/side/handleY/dragging，默认 BOTTOM/RIGHT/中下部）；@Param 输入 currentIndex/isOnline/holdingSide/controller(TabsController)/isLandscape；页签项只读数组（图标+文案+索引，含页签 0 动态图标文案逻辑——未连接 wand_and_stars '连接向导'/已连接 camera '拍摄'，自 Index.tabZeroBar/barOf 迁入）；实现底部悬浮展开形态：半透明深色圆角胶囊容器 + 三页签项（SymbolGlyph 图标/Text 文案、选中绿 #2E7D32、未选 #999999）+ 点击 controller.changeIndex + 底部手势条安全区边距 — entry\src\main\ets\components\TabBarFloat.ets
- [x] T007 [US1] TabBarFloat 侧边收起把手与自动收起状态机：半露圆角把手形态（Symbol 图标、side 缘贴边、handleY 默认屏幕中下部、Stack 最上层 hitTest 优先命中，把手区域外点按穿透到取景画面对焦）；点按把手 SIDE→BOTTOM（animateTo ≤0.5s）；@Monitor(currentIndex/isOnline) 联动——currentIndex===0 && isOnline 进入（值变化）→ SIDE（≤1s，SC-001）、currentIndex!==0 || !isOnline → 立即 BOTTOM（FR-003/004/005 切页恢复/向导态不收起/断连立即恢复）；手动展开后停留拍摄页保持展开不重复自动收起 — entry\src\main\ets\components\TabBarFloat.ets
- [x] T008 [US1] Index 集成自绘页签栏：Navigation 内改 Stack{ Tabs(...); TabBarFloat(...) }，Tabs 加 .barHeight(0) 永久隐藏系统栏；移除 floatingStyle 构造/barFloatingStyle/barOverlap/tabZeroBar/barOf（tabZeroBar/barOf 逻辑已迁入 T006）；保留 onChange→onTabChanged 链路（切离拍摄页签停取景流）与 isOnline()（依赖 T006、T007）— entry\src\main\ets\pages\Index.ets

**Checkpoint**: US1 独立可验——收起/展开/切页恢复/断连恢复全通，取景画面无底部胶囊遮挡。

---

## Phase 4: User Story 2 - 拍摄页底部布局重排（去 AF、快门居中） (Priority: P1)

**Goal**: 底部控件行移除独立 AF 按钮，快门水平居中；点画面对焦保留；底部安全区 padding 收窄。
**Independent Test**: dumpLayout 验证无 AF 节点、快门几何中心与容器中线对齐（SC-005）→ 点画面 hilog 断言 AfDrive 0x90C1 → 快门可拍摄。

- [x] T009 [P] [US2] RemoteControlPage 布局重排：删除 afControl @Builder 定义及竖屏 controlsBar / 横屏 controlsOverlay 两处调用；快门行（shutterControl）两分支水平居中（justifyContent center，快门忙碌 LoadingProgress 态同样居中）；controlsBar 底部安全区 padding 由 FLOATING_BAR_CLEARANCE（96vp）收窄至约 40vp（收起态无胶囊遮挡，手势条安全区）；点画面对焦（liveContent 的 Image onClick doAfDrive）与拍摄流程不动 — entry\src\main\ets\pages\RemoteControlPage.ets

**Checkpoint**: US2 独立可验——无 AF、快门居中、对焦与拍摄不受影响。

---

## Phase 5: User Story 3 - 相机状态行（电量/对焦模式/白平衡） (Priority: P1)

**Goal**: 取景画面与快门行之间显示状态行：电量（电池图标+百分比）、对焦模式文本、白平衡文本；属性查询取数、事件驱动刷新、单属性不可用显示 `--`。
**Independent Test**: mock 扩展后连接 → dumpLayout 验证状态行位置与三芯片文本与 mock 上报一致（SC-006）→ mock 轮换后 ≤2s 刷新复验（SC-007）。

- [x] T010 [US3] ShootTab 状态行数据链 refreshCameraStatus()：并行 client.getProp(PtpPropCode.FOCUS_MODE)/getProp(PtpPropCode.WHITE_BALANCE)/getBatteryLevel() 写 CameraInfoModel.focusModeText/whiteBalanceText/batteryPercent（文本取 PropDescParsed 文本当前值，相机上报直显不做语义翻译 FR-014；电量 0-100 外置 '--'；单属性失败单独 catch 置 '--' 不影响其余 FR-012）；调用时机=激活进入（isTabActive && isOnline）一次 + onCameraEvent 的 DEVICE_PROP_CHANGED(0x4006) 与既有 refreshProps() 并行触发（FR-013，≤2s SC-007）（依赖 T002、T003）— entry\src\main\ets\pages\RemoteControlPage.ets
- [x] T011 [US3] statusRow 状态行 UI：新增 @Builder 三芯片 Row——电量芯片（电池 Symbol 图标分档映射 + 百分比文本）、对焦模式芯片、白平衡芯片；半透明深色底白字与参数条芯片同风格；竖屏插入 Column 中取景 Stack 与 controlsBar 之间（FR-011 位置）；读 conn.cameraInfo 三 @Trace 字段直显（依赖 T010）— entry\src\main\ets\pages\RemoteControlPage.ets

**Checkpoint**: US3 独立可验——三芯片显示、事件刷新、单属性降级 `--` 全通；P1 三故事（MVP 主体）完成。

---

## Phase 6: User Story 4 - 页签栏拖动到边缘收起 (Priority: P2)

**Goal**: 展开态页签栏可拖动，拖至左/右缘阈值内松手收起吸附该侧（≤0.5s），未达阈值回弹；收起态把手沿缘垂直拖动定位。
**Independent Test**: uinput 注入拖动手势至左缘 → 观察收起吸附左侧 → 注入把手沿缘拖动 → dumpLayout 验证位置保持（SC-004）→ 未达阈值注入验证回弹。

- [x] T012 [US4] 展开态页签栏 PanGesture 拖动收起：拖动中栏体跟手（临时偏移态），松手按水平位移朝向与距离判定——朝左/右缘超过阈值（屏宽相关）→ 收起吸附该侧（animateTo ≤0.5s SC-004）；未达阈值 → animateTo 回弹底部原位（FR-006 回弹分支）；拖动仅操作 TabBarFloat 自身状态不触碰 CameraConnection（拍摄互不干扰 Edge）（依赖 T007）— entry\src\main\ets\components\TabBarFloat.ets
- [x] T013 [US4] 收起态把手沿缘垂直拖动定位：把手 PanGesture 垂直位移跟手，位置 clamp 合法范围（顶部约参数条下缘 ~ 底部快门行上缘），松手停留合法位置（FR-007）；拖动中导航事件（切页签/推子页）令拖动上下文失效按目标形态收敛（Edge）（依赖 T012）— entry\src\main\ets\components\TabBarFloat.ets

**Checkpoint**: US4 独立可验——拖动收起、沿缘定位、回弹三路径全通。

---

## Phase 7: User Story 5 - 遥控拍照完整横屏适配 (Priority: P2)

**Goal**: 横屏分支融入全部新元素：状态行浮底排布、快门居中、把手横屏 clamp、旋转状态保持；模拟器降级为代码审查 + 竖屏回归。
**Independent Test**: 代码审查两分支全元素覆盖（SC-008：取景/参数条/状态行/快门/把手）+ 竖屏全量回归不破坏；运行时验证留真机遗留项。

- [x] T014 [US5] 横屏状态行排布：landscape Stack 分支新增 statusRow 融入浮底区（与 toastOverlay/controlsOverlay 不重叠不越界，快门行上方），与竖屏共用 statusRow @Builder；横屏分支删除 afControl 的部分若 T009 未覆盖则补齐（FR-015）（依赖 T009、T011）— entry\src\main\ets\pages\RemoteControlPage.ets
- [x] T015 [US5] 横屏把手适配与旋转保持：TabBarFloat 消费 isLandscape——把手 clamp 范围/默认位置横屏重算、旋转过程收起/展开状态保持并 clamp 到新范围不越界（FR-017）；Index 增加横竖屏判定（mediaquery 方向监听）传入 isLandscape；两分支全元素覆盖自查（取景铺满/参数条浮顶/状态行/快门居中/把手，SC-008 代码审查点）（依赖 T008、T014）— entry\src\main\ets\components\TabBarFloat.ets + entry\src\main\ets\pages\Index.ets

**Checkpoint**: US5 代码级完成——横屏分支全元素覆盖自查通过，竖屏回归不受影响。

---

## Phase 8: User Story 6 - 智感握姿适配 (Priority: P3)

**Goal**: 真机握持检测驱动把手靠侧（motion API）；模拟器降级默认右侧无错。
**Independent Test**: 模拟器验证默认右侧显示、canIUse/801 降级日志、无崩溃（Story 6 验收 2）；真机验证留真机遗留项。

- [x] T016 [P] [US6] 权限声明：module.json5 requestPermissions 新增 ohos.permission.DETECT_GESTURE（reason 引用 string 资源 + usedScene：EntryAbility / 进入拍摄页时机）；string.json 新增权限 reason 字符串资源（中文说明握持识别用途）— entry\src\main\module.json5 + entry\src\main\resources\base\element\string.json
- [x] T017 [US6] motion 握持订阅与把手换侧：Index aboutToAppear 订阅 motion.on('holdingHandChanged')（@kit.MultimodalAwarenessKit，canIUse('SystemCapability.MultimodalAwareness.Motion') 预检 + try/catch BusinessError 801/201 降级默认右侧记日志）、aboutToDisappear 反订阅；HoldingHandStatus 映射 holdingSide（LEFT_HAND_HELD→LEFT、RIGHT_HAND_HELD→RIGHT、NOT_HELD/BOTH_HANDS_HELD/UNKNOWN_STATUS→保持）传入 TabBarFloat；TabBarFloat 收起态把手跟随 holdingSide 换侧（依赖 T008、T016）— entry\src\main\ets\pages\Index.ets + entry\src\main\ets\components\TabBarFloat.ets

**Checkpoint**: US6 降级路径验证通过（默认右侧、无错、日志可查）；真机换侧留遗留项。

---

## Phase 9: Polish & Cross-Cutting Concerns

- [x] T018 底部间距常量复查收敛：FLOATING_BAR_CLEARANCE 引用点复查（toastOverlay 横屏 FLOATING_BAR_CLEARANCE+12 / 竖屏 12 / controlsBar padding 调整后一致性），按收起后新布局收敛调整；清理不再使用的 import/常量/浮层引用；tab-flip 5 处插桩 Logger.debug 保留不删（未来复现定位）— entry\src\main\ets\pages\RemoteControlPage.ets + entry\src\main\ets\pages\ConnStateUi.ets
- [x] T019 文档记录：docs/03 §7 新增实现记录——自绘 TabBarFloat 方案与决策依据（否决系统栏/迷你栏备选）、motion 握持订阅与 801/201 降级链、mock 0x1014/轮换/0x4006 事件扩展说明、真机遗留项清单更新（横屏旋转/握姿真机表现/尼康 0x500A 枚举文本）— docs\03-ptp-protocol-notes.md

---

## Phase 10: Verification

<!-- verification_scope: build+ui -->

（Rev.3 真机直测：应用户要求跳过模拟器/mock 验证，直接真机 HUAWEI Mate 80 Pro Max（5MT0226204004206，API 26，与 targetSdkVersion 26.0.0 匹配）+ 真实尼康相机（WiFi AP 模式）验证。原 mock 重启任务由真机环境确认替代；此前降级的真机遗留项转正纳入：横屏旋转运行时（US5）、智感握姿（US6）、尼康 0x500A 枚举文本与电量/白平衡真实上报（US3）。预检已确认：真机在线、debug 签名 HAP 可安装真机（install bundle successfully）。）

**Purpose**: 真机环境确认、构建、部署真机、逐用户故事真机 UI 验证（原降级项转正）。

- [X] T020 真机验证环境确认：hdc 真机 5MT0226204004206 在线；手机已加入相机 AP WiFi（ifconfig wlan0 为相机网段、ping 相机网关可达）；相机 AP 模式就绪可 PTP/IP 连接（向导自动地址发现：DHCP 网关 → 同网段 .1 → 固定 192.168.125.1 兜底，docs/03 记录 #2）— 替代原 mock 重启任务（真机直测无需 mock）（已完成：ping 相机网关 0% 丢包、wlan0=192.168.1.2/24）
- [X] T021 Build project and fix any compilation errors：执行 `devecocli build`，修复编译错误并迭代直至成功（ArkTS strict：无 any/未知类型、@Builder 传参规则、@ComponentV2 装饰器纪律）（已完成：真机版一次通过；Bug1~3 修复轮重构后再次一次通过）
- [X] T022 Deploy application to real phone：部署到真机 5MT0226204004206 并启动（hdc -t 5MT0226204004206 install -r → aa start -a EntryAbility -b com.yuban32.lens_bridge）（已完成：真机 install successfully + 启动成功；Bug1~3 修复版改部署模拟器 Mate 90 Pro 验证）
- [X] T023 Run UI verification on real device：逐用户故事真机验证——US1 收起（SC-001 ≤1s、把手几何离开底部）/展开（SC-002）/切页恢复（SC-003）；US2 无 AF+快门居中几何（SC-005）+点画面对焦真机日志（0x90C1 AfDrive）+真机实拍（0x9207，会真实拍摄一张）；US3 状态行对真实相机上报（电量 0x5001/白平衡 0x5005 预期可用；对焦 0x500A 若尼康不支持则 '--' 降级——真机联调确认点，对照 docs Open Question）；US4 拖动收起吸附/沿缘定位/回弹（SC-004）；US5 **横屏旋转运行时验证**（真机旋转，SC-008 运行时部分转正：取景铺满/状态行/快门/把手横屏排布实测）；US6 **智感握姿真机验证**（Mate 80 Pro Max 机型能力：设置"智感握姿"开关存在性、左/右手握持把手换侧、DETECT_GESTURE 201 授权路径实测，官方模式无运行时申请——若恒 201 则确认为遗留项）；全程 faultlog 无新增 jscrash/cppcrash（SC-009）（已完成：用户真机人工直测通过主体功能，发现 4 Bug；Bug1~3 已修复并经模拟器 + mock_v3.4 回归验证全通过（docs/03 记录 #13），Bug4 相机休眠唤醒取景不恢复待修，尼康 0x500A 枚举语义与 ISO Auto 检测转下次真机标定）

---

## 📊 Dependency Graph

## Dependencies & Execution Order

### Phase Dependencies

- **Setup（T001）**: 无依赖，立即可执行
- **Foundational（T002~T005）**: 依赖 Setup；阻塞 US3（数据链）与其后验证
- **User Stories（US1~US6）**: US1 不依赖 Foundational（不同文件）但单代理按编号顺序执行；US2 可与 US1 并行（不同文件）；US3 依赖 Foundational + US2（同文件顺序）；US4 依赖 US1；US5 依赖 US1+US2+US3；US6 依赖 US1
- **Polish（T018~T019）**: 依赖全部用户故事完成
- **Verification（T020~T023）**: 依赖 Polish 完成；内部严格顺序 T020→T021→T022→T023

### User Story Dependencies

- **US1（P1，MVP）**: T006→T007→T008 同文件链，顺序执行
- **US2（P1）**: T009 单任务，与 US1 链文件不相交
- **US3（P1）**: T010（依赖 T002/T003/T005）→T011（依赖 T010）；与 US2 同文件（RemoteControlPage.ets）顺序执行
- **US4（P2）**: T012（依赖 T007）→T013（依赖 T012），与 US1 同文件（TabBarFloat.ets）顺序执行
- **US5（P2）**: T014（依赖 T009/T011）→T015（依赖 T008/T014），跨 RemoteControlPage.ets/Index.ets/TabBarFloat.ets
- **US6（P3）**: T016（纯配置，随时可执行）→T017（依赖 T008/T016）

### Within Each User Story

- 类型/枚举与数据链先行，UI 渲染后行（US3: T010→T011）
- 组件骨架先于状态机先于宿主集成（US1: T006→T007→T008）
- 核心交互先于增强交互（US4: 拖动收起先于沿缘定位）

```mermaid
graph TD
    T001[T001 基线构建] --> T002[T002 PtpPropCode]
    T001 --> T003[T003 CameraInfoModel]
    T001 --> T004[T004 mock 0x1014]
    T004 --> T005[T005 mock 轮换+事件]
    T002 --> T010
    T003 --> T010
    T005 --> T010
    T006[T006 TabBarFloat 骨架+底部形态] --> T007[T007 把手+状态机]
    T007 --> T008[T008 Index 集成]
    T008 --> T012[T012 展开栏拖动收起]
    T012 --> T013[T013 把手沿缘拖动]
    T009[T009 布局重排] --> T014
    T010[T010 状态行数据链] --> T011[T011 statusRow UI]
    T011 --> T014[T014 横屏状态行]
    T008 --> T015
    T014 --> T015[T015 横屏把手+旋转]
    T016[T016 权限声明] --> T017[T017 motion 订阅换侧]
    T008 --> T017
    T013 --> T018[T018 间距常量收敛]
    T009 --> T018
    T017 --> T019[T019 文档记录]
    T015 --> T019
    T019 --> T020[T020 重启 mock]
    T020 --> T021[T021 构建]
    T021 --> T022[T022 部署]
    T022 --> T023[T023 UI 验证]
```

## ⚡ Parallel Execution Guide

| Phase | Tasks | Required Files | Execution Notes |
|---|---|---|---|
| Foundational | T002, T003, T004 | PtpConstants.ets / CameraTypes.ets / mock_v3.py | 三任务不同文件可并行；T005 依赖 T004 同文件顺序执行 |
| US1×US2 | T006~T008 与 T009 | TabBarFloat.ets+Index.ets 与 RemoteControlPage.ets | 文件不相交可并行；单代理时按 T006→T007→T008→T009 顺序 |
| US6 配置 | T016 | module.json5+string.json | 与任意代码任务可并行（纯配置） |
| Polish | T018, T019 | RemoteControlPage.ets+ConnStateUi.ets 与 docs/03 | 不同文件可并行；均需在 US 全部完成后执行 |

## Notes

- [P] 任务=不同文件、无未完成依赖；单实现代理按编号顺序执行即可。
- 每故事 Checkpoint 处可独立验证后再继续（增量交付）。
- 模拟器坐标参考（vpr 3.5）：tab 中心 y≈2538（x≈351/640/901）；向导"开始连接" (640,1485)。
- mock 局限提醒：无 ObjectAdded→拍后回显不可验；比例 8s 轮换；24 操作码广播——UI 验证以状态行/把手/快门几何为主。

## Parallel Example

```bash
# Foundational 三路并行（不同文件）:
Task: "T002 PtpPropCode 新增 FOCUS_MODE"    # entry/src/main/ets/core/ptp/PtpConstants.ets
Task: "T003 CameraInfoModel 新增状态字段"    # entry/src/main/ets/model/CameraTypes.ets
Task: "T004 mock_v3 0x1014 应答表"          # C:/Users/ww965/AppData/Local/Temp/deveco/nlink/mock_v3.py

# US1 链与 US2 并行（文件不相交）:
Task: "T006 TabBarFloat 骨架+底部形态"       # entry/src/main/ets/components/TabBarFloat.ets
Task: "T009 RemoteControlPage 布局重排"      # entry/src/main/ets/pages/RemoteControlPage.ets
```

## Implementation Strategy

### MVP First（P1 全量）

1. 完成 Setup + Foundational（T001~T005）
2. 完成 US1 页签收起/展开（T006~T008）→ **独立验证**（SC-001/002/003）
3. 完成 US2 布局重排（T009）+ US3 状态行（T010~T011）→ **独立验证**（SC-005/006/007）
4. **STOP and VALIDATE**: P1 三故事全通过 = MVP 交付点

### Incremental Delivery

1. T001~T005 地基 → 2. US1 → 验证 → 3. US2+US3 → 验证（MVP）→ 4. US4 拖动增强 → 验证 → 5. US5 横屏 → 审查+回归 → 6. US6 握姿 → 降级验证 → 7. Polish → 8. Verification（build+UI）

### Parallel Team Strategy（如多代理）

- 代理 A: US1→US4→US6（TabBarFloat.ets/Index.ets 链）
- 代理 B: US2→US3→US5（RemoteControlPage.ets 链）
- T004/T005 mock 与 T016 配置可由任一代理穿插完成

---

## Summary Report

- **总任务数**: 23（T001~T023）
- **按故事分布**: Setup 1 / Foundational 4 / US1 3 / US2 1 / US3 2 / US4 2 / US5 2 / US6 2 / Polish 2 / Verification 4
- **P1 主体（MVP 范围）**: Setup + Foundational + US1 + US2 + US3 = 11 任务（T001~T011）——页签收起/展开、布局重排、状态行三大主干
- **并行机会**: T002/T003/T004 三路并行；T009 可与 US1 链并行；T016 纯配置随时可插
- **独立测试标准**: 每故事 Checkpoint 列明 dump 几何/文本断言 + hilog 断言（US1: SC-001/002/003；US2: SC-005 + 0x90C1；US3: SC-006/007；US4: SC-004；US5: SC-008 代码审查+回归；US6: 降级无错）
- **建议 MVP**: T001~T011 完成即可交付 P1 全量（收起/展开/重排/状态行），US4/US5/US6 为增量增强

---

## Rev.4 执行记录：仿华为相机拍摄页重构（2026-12-01，plan `huawei-style-shoot-page-refactor`）

应用户需求整体重构拍摄页（去 Tabs → Navigation 入口 + 焦段芯片 + 单一 Column 横竖屏重排），TabBarFloat/DETECT_GESTURE 方案退役：

- [x] T101 备份 16 文件快照 → `C:\Users\ww965\AppData\Local\Temp\deveco\nlink\backup_prerefactor\`（回滚保障，未 git commit，基线 467783a）
- [x] T102 mock 升 v3.5：0x5008 FocalLength UINT16 枚举 [16,24,35,50] 应答 + 轮换 + self_test 对拍（后续会话再升 v3.6：0x100E→ObjectAdded 0x4002 事件广播 + 0x1007 动态句柄 + CMD_REQ 日志补齐）
- [x] T103 PtpPropCode.FOCAL_LENGTH=0x5008；状态行新增焦段芯片（mm 整数直显，单位待真机标定）
- [x] T104 ShootTab 单一 Column 重构：控制行[影库缩略图入口|快门|设置齿轮]、入口缩略图数据链、pushPathByName 导航、删除横屏浮层分支与 isTabActive/barExpanded/isLandscape
- [x] T105 Index 重构为纯 Navigation 条件渲染（在线 ShootTab / 离线向导）；删除 components/TabBarFloat.ets
- [x] T106 Gallery/Settings NavDestination 化（router_map 注册）+ onPop 恢复取景；ConnectWizardPage 设置齿轮保底入口
- [x] T107 module.json5 删 DETECT_GESTURE 权限 + string.json 删对应 reason
- [x] T108 模拟器全量回归（mock v3.5→v3.6）：连接/取景/入口缩略图/影库/设置/返回恢复/拍照联动/断连存活/横竖屏双向/faultlog——全矩阵通过。回归中发现并修复：入口缩略图链（mock ObjectInfo 补第 4 空串 PTP-STR）；返回恢复取景（onBackPressed + `pop(1)`——`pop(true)` 命中 animated 重载陷阱）；**Bug 5 断连 jscrash**（@Computed 原子判空 + 扁平 if/else-if 链，两次复现两次验证）；拍照联动（mock v3.6 ObjectAdded 事件补齐）。详见 docs/03 记录 #14
- [x] T109 文档：docs/03 记录 #14 + §4 属性表补 0x5008；tasks.md 本节；spec.md 历史注记

**Rev.4 遗留**：0x5008 单位真机标定；Bug 4（相机休眠唤醒取景不恢复）待修；Bug 5 与本轮重构真机复验。

**Rev.4 修正（同日，plan `landscape-dedicated-shoot-layout`）**：用户修正 T104"单一 Column 横竖屏重排"决策——横屏观感"变形"，改横屏专用三栏 Row（左参数纵栏 | 中央取景 | 右芯片纵栏 + 右缘控制纵列：设置顶/快门中/影库底），竖屏逐像素保持。mediaquery 方向监听（`UIContext.getMediaQuery()` 版规避模块级 matchMediaSync 废弃）驱动 build() 双分支；4 芯片抽无参 @Builder 竖横复用；横屏快门 (2657,591) 拍摄链 + 双向旋转切换 + 竖屏基准回归全过，faultlog 零新增。详见 docs/03 记录 #15。真机新增遗留：横屏左右边缘刘海/圆角避让。

**Rev.4 再修正（同日，plan `portrait-lock-sensor-landscape`）**：用户再修正横屏触发机制——窗口恒竖屏锁定（module.json5 `orientation: "portrait"`），`sensor.onAccelerometer` 加速度传感器检测设备横置（阈值 5、防抖 2 次、平放不切换、try/catch 降级恒竖屏），窗内 `rotate({angle})` 旋转绘制 #15 三栏。经两轮用户报障迭代出旋转容器尺寸定式：旋转 Stack 补 '100%' 铺满内容区 → 包裹层尺寸弃 display 整窗、改 `.onAreaChange` 内容区实测（Area.width 是 Length 非 number）→ 沉浸式安全区=独立黑背景层 `expandSafeArea([SafeAreaType.SYSTEM],[SafeAreaEdge.TOP,BOTTOM])`（内容仍限 [0,136][1280,2734]，条带 #FFFFFF→#000000）。双向旋转完整周期 0→270→0→90→0 + 两方向旋转态拍摄链（(640,311)@270 / (639,2559)@90 → txid 3146/9042 → ObjectAdded 0x00010006/07 → 回显随旋转归位）+ pid 全程不变 + faultlog 零新增，全过。详见 docs/03 记录 #16。真机新增遗留：加速度计实测标定、沉浸式后刘海/圆角避让。

**Rev.4 样式微调（同日，plan `landscape-rail-centering`）**：用户反馈横屏左参数纵栏 title/content 沿栏中线居中（rail 容器与项体 alignItems Center、删 padding left 16）+ ISO content 去前缀（`formatPropValue` 单点全局生效，竖屏横屏同步 "ISO 100"→"100"，用户批准竖屏同改）。angle90 文本 y≈304 / angle270 y≈2566 双态零偏差居中；竖屏 ISO content 新基准 [757,212][843,269]（列中心 x=800），其余基准逐像素不变；旋转周期 90→0→270→0 + pid 稳定 + faultlog 零新增。详见 docs/03 记录 #17。
